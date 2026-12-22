import type { Options } from "./index.js";
import { identity } from "./proof.js";
import { Channel, SfuError } from "./socket.js";

const JOIN_TIMEOUT_MS = 120_000;
const ATTEMPT_TIMEOUT_MS = 10_000;
const MAX_RETRY_DELAY_MS = 10_000;

export type Session = { channel: Channel; memberId: string; members: string[] };

export function isRetryable(error: unknown) {
  return (
    error instanceof SfuError &&
    [
      "DISCONNECTED",
      "GRANT_EXPIRED",
      "INTERNAL_UNAVAILABLE",
      "AUTH_UNAVAILABLE",
      "CAPACITY_EXHAUSTED",
    ].includes(error.code)
  );
}

export const sleep = (ms: number) => new Promise<void>((resolve) => setTimeout(resolve, ms));

async function receiveSession(channel: Channel, requestId: string): Promise<Session> {
  const response = await channel.receive("session.join", requestId);
  const { body: state } = await channel.receive("session.snapshot");
  const memberId = response.body.memberId;
  if (
    response.status !== "ok" ||
    typeof memberId !== "string" ||
    state.self.memberId !== memberId ||
    state.self.status !== "active" ||
    state.revision !== response.body.revision ||
    !Array.isArray(state.members) ||
    !state.members.includes(memberId)
  )
    throw new SfuError("BAD_REQUEST");
  return { channel, memberId, members: state.members };
}

export class JoinAttempt {
  private readonly id = crypto.randomUUID();
  private readonly key = identity();
  private readonly options: Options;
  private readonly roomId: string;

  constructor(options: Options, roomId: string) {
    this.options = options;
    this.roomId = roomId;
  }

  private requestGrant(publicKey: JsonWebKey, signal: AbortSignal) {
    return Promise.race([
      this.options.getGrant({
        purpose: "join",
        roomId: this.roomId,
        publicKey,
        signal,
      }),
      new Promise<never>((_, reject) =>
        signal.addEventListener("abort", () => reject(new SfuError("DISCONNECTED")), {
          once: true,
        }),
      ),
    ]);
  }

  async connect(request: { signal?: AbortSignal } | { recoverForLeave: true }): Promise<Session> {
    const key = await this.key;
    const recoveringForLeave = "recoverForLeave" in request;
    const signal = recoveringForLeave ? undefined : request.signal;
    let joinSent = recoveringForLeave;
    let interval = 250;
    let retryUntil = Date.now() + JOIN_TIMEOUT_MS;
    while (Date.now() < retryUntil) {
      const canceling = recoveringForLeave || signal?.aborted === true;
      if (canceling && !joinSent) throw new SfuError("ABORTED");
      const deadline = AbortSignal.timeout(
        Math.min(ATTEMPT_TIMEOUT_MS, Math.max(0, retryUntil - Date.now())),
      );
      const stop = signal && !canceling ? AbortSignal.any([signal, deadline]) : deadline;
      let channel: Channel | undefined;
      const interrupt = () => channel?.close();
      try {
        const grant = await this.requestGrant(key.publicKey, stop);
        if (grant.signalUrl !== this.options.signalUrl || !grant.signalUrl.startsWith("wss://"))
          throw new SfuError("GRANT_INVALID");
        if (stop.aborted) continue;
        channel = new Channel(grant.signalUrl);
        stop.addEventListener("abort", interrupt, { once: true });
        const { body } = await channel.receive("session.challenge");
        if (body.audience !== this.options.audience || typeof body.nonce !== "string")
          throw new SfuError("PROOF_INVALID");
        const proof = await key.sign(grant.token, body.audience, body.nonce).catch(() => {
          throw new SfuError("GRANT_INVALID");
        });
        channel.send("session.join", this.id, {
          token: grant.token,
          proof,
          ...(canceling ? { cancel: true } : {}),
        });
        if (!joinSent) {
          retryUntil = Date.now() + JOIN_TIMEOUT_MS;
          joinSent = true;
        }
        return await receiveSession(channel, this.id);
      } catch (error) {
        channel?.close();
        if (signal?.aborted && !canceling) continue;
        if (
          signal?.aborted &&
          error instanceof SfuError &&
          ["NOT_FOUND", "MEMBER_ENDED"].includes(error.code)
        )
          throw new SfuError("ABORTED");
        if (!isRetryable(error)) throw error;
        const remaining = Math.max(0, retryUntil - Date.now());
        const delay = interval / 2 + Math.floor(Math.random() * (interval / 2 + 1));
        await sleep(Math.min(remaining, delay));
        interval = Math.min(MAX_RETRY_DELAY_MS, interval * 2);
      } finally {
        stop.removeEventListener("abort", interrupt);
      }
    }
    throw new SfuError("JOIN_OUTCOME_UNKNOWN");
  }
}
