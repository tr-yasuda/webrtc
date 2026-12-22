import type { Options } from "./index.js";
import { identity } from "./proof.js";
import { Channel, SfuError } from "./socket.js";
export type Session = { channel: Channel; memberId: string; members: string[] };
export function transient(error: unknown) {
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
export class JoinAttempt {
  private readonly id = crypto.randomUUID();
  private readonly key = identity();
  private readonly options: Options;
  private readonly roomId: string;
  constructor(options: Options, roomId: string) {
    this.options = options;
    this.roomId = roomId;
  }
  async connect(signal?: AbortSignal, lookup = false): Promise<Session> {
    const key = await this.key;
    let sent = lookup;
    let interval = 250;
    let until = Date.now() + 120000;
    while (Date.now() < until) {
      const cancel = lookup || !!signal?.aborted;
      if (cancel && !sent) throw new SfuError("ABORTED");
      const deadline = AbortSignal.timeout(Math.min(10000, Math.max(0, until - Date.now())));
      const stop = signal && !cancel ? AbortSignal.any([signal, deadline]) : deadline;
      let channel: Channel | undefined;
      const interrupt = () => channel?.close();
      try {
        const grant = await Promise.race([
          this.options.getGrant({
            purpose: "join",
            roomId: this.roomId,
            publicKey: key.publicKey,
            signal: stop,
          }),
          new Promise<never>((_, reject) =>
            stop.addEventListener("abort", () => reject(new SfuError("DISCONNECTED")), {
              once: true,
            }),
          ),
        ]);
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
          ...(cancel ? { cancel: true } : {}),
        });
        if (!sent) until = Date.now() + 120000;
        sent = true;
        const response = await channel.receive("session.join", this.id);
        const snapshot = await channel.receive("session.snapshot");
        const memberId = response.body.memberId;
        const state = snapshot.body;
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
      } catch (error) {
        channel?.close();
        if (signal?.aborted && !cancel) continue;
        if (
          signal?.aborted &&
          error instanceof SfuError &&
          ["NOT_FOUND", "MEMBER_ENDED"].includes(error.code)
        )
          throw new SfuError("ABORTED");
        if (!transient(error)) throw error;
        await sleep(
          Math.min(
            Math.max(0, until - Date.now()),
            interval / 2 + Math.floor(Math.random() * (interval / 2 + 1)),
          ),
        );
        interval = Math.min(10000, interval * 2);
      } finally {
        stop.removeEventListener("abort", interrupt);
      }
    }
    throw new SfuError("JOIN_OUTCOME_UNKNOWN");
  }
}
