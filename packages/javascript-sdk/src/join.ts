import type { Grant, Options } from "./index.js";
import { identity } from "./proof.js";
import { Channel, SfuError } from "./socket.js";

const JOIN_TIMEOUT_MS = 120_000;
const ATTEMPT_TIMEOUT_MS = 10_000;
const MAX_RETRY_DELAY_MS = 10_000;

export type Session = {
  channel: Pick<Channel, "send" | "receive" | "close" | "onSnapshot" | "onDisconnect">;
  memberId: string;
  members: string[];
  revision: number;
};

export function isRetryable(error: SfuError) {
  if (error.code === "RESOURCE_LIMIT") return error.retryAfterMs !== undefined;
  return [
    "DISCONNECTED",
    "GRANT_EXPIRED",
    "INTERNAL_UNAVAILABLE",
    "AUTH_UNAVAILABLE",
    "CAPACITY_EXHAUSTED",
  ].includes(error.code);
}

export function sleep(ms: number, signal?: AbortSignal) {
  return new Promise<void>((resolve) => {
    if (signal?.aborted) return resolve();
    const timer = setTimeout(finish, ms);
    signal?.addEventListener("abort", finish);
    function finish() {
      clearTimeout(timer);
      signal?.removeEventListener("abort", finish);
      resolve();
    }
  });
}

async function receiveSession(
  channel: Channel,
  joined: { memberId: string; revision: number },
): Promise<Session> {
  const { body: state } = await channel.receive("session.snapshot");
  const memberId = joined.memberId;
  if (
    typeof memberId !== "string" ||
    state.self.memberId !== memberId ||
    state.self.status !== "active" ||
    !Number.isSafeInteger(state.revision) ||
    state.revision !== joined.revision ||
    !Array.isArray(state.members) ||
    !state.members.includes(memberId)
  )
    throw new SfuError("BAD_REQUEST");
  return { channel, memberId, members: state.members, revision: state.revision };
}

type ConnectionRequest =
  | { intent: "join" | "recover"; signal?: AbortSignal }
  | { intent: "cancel" | "leave"; signal?: never };

export class JoinAttempt {
  private firstSentAt?: number;
  private readonly retryAt = { join: 0, cancel: 0 };

  private readonly id = crypto.randomUUID();
  private readonly key = identity();
  private readonly options: Options;
  private readonly roomId: string;

  constructor(options: Options, roomId: string) {
    this.options = options;
    this.roomId = roomId;
  }

  needsLookup(error: unknown) {
    return (
      this.firstSentAt !== undefined &&
      error instanceof SfuError &&
      (error.code === "REAUTH_REQUIRED" || error.code === "JOIN_OUTCOME_UNKNOWN")
    );
  }

  private async requestGrant(publicKey: JsonWebKey, signal: AbortSignal) {
    if (signal.aborted) throw new SfuError("DISCONNECTED");
    const { promise, reject } = Promise.withResolvers<never>();
    const onAbort = () => reject(new SfuError("DISCONNECTED"));
    signal.addEventListener("abort", onAbort, { once: true });
    try {
      const grant = Promise.resolve().then(() => {
        if (signal.aborted) throw new SfuError("DISCONNECTED");
        return this.options.getGrant({ purpose: "join", roomId: this.roomId, publicKey, signal });
      });
      return await Promise.race([promise, grant]);
    } finally {
      signal.removeEventListener("abort", onAbort);
    }
  }

  async connect(request: ConnectionRequest): Promise<Session> {
    const key = await this.key;
    const startedAt = performance.now();
    let interval = 250;
    let { intent, signal } = request;
    for (;;) {
      const now = performance.now();
      // 許可の取得にかかった時間で、初回送信後の照会期間を短縮しない。
      const retryFrom = Math.max(startedAt, this.firstSentAt ?? startedAt);
      const remaining = Math.ceil(retryFrom + JOIN_TIMEOUT_MS - now);
      if (remaining <= 0) throw new SfuError("JOIN_OUTCOME_UNKNOWN");
      if (signal?.aborted) {
        if (intent === "recover" || this.firstSentAt === undefined) throw new SfuError("ABORTED");
        intent = "cancel";
        signal = undefined;
      }
      // 退出のための再接続で通常の join を送ると、切断中の参加者の復旧期限が解除される。
      const operation = intent === "leave" || intent === "cancel" ? "cancel" : "join";
      const wait = Math.ceil(this.retryAt[operation] - now);
      if (wait > 0) {
        await sleep(Math.min(wait, remaining), signal);
        continue;
      }
      const deadline = AbortSignal.timeout(Math.min(ATTEMPT_TIMEOUT_MS, remaining));
      const stop = signal ? AbortSignal.any([signal, deadline]) : deadline;
      let minimum: number;
      try {
        const result = await this.exchange(key, operation, stop);
        if ("channel" in result) return result;
        minimum = result.retryAfterMs;
      } catch (error) {
        if (signal?.aborted) continue;
        if (!(error instanceof SfuError)) throw error;
        if (intent === "cancel" && (error.code === "NOT_FOUND" || error.code === "MEMBER_ENDED"))
          throw new SfuError("ABORTED");
        if (!isRetryable(error)) throw error;
        minimum = error.retryAfterMs ?? 0;
      }
      const jitter = interval / 2 + Math.floor(Math.random() * (interval / 2 + 1));
      this.retryAt[operation] = performance.now() + Math.max(minimum, jitter);
      interval = Math.min(MAX_RETRY_DELAY_MS, interval * 2);
    }
  }

  private async exchange(
    key: Awaited<ReturnType<typeof identity>>,
    operation: "join" | "cancel",
    stop: AbortSignal,
  ): Promise<Session | { retryAfterMs: number }> {
    let grant: Grant;
    let channel: Channel;
    try {
      grant = await this.requestGrant(key.publicKey, stop);
      if (grant.signalUrl !== this.options.signalUrl || !grant.signalUrl.startsWith("wss://"))
        throw new SfuError("GRANT_INVALID");
      if (stop.aborted) throw new SfuError("DISCONNECTED");
      channel = new Channel(grant.signalUrl);
    } catch (error) {
      // 送信後に許可の取得や接続開始で失敗しても、入室は既に確定している可能性がある。
      if (this.firstSentAt !== undefined && error instanceof TypeError)
        throw new SfuError("DISCONNECTED");
      throw error;
    }

    const interrupt = () => channel.close();
    stop.addEventListener("abort", interrupt, { once: true });
    try {
      const { body } = await channel.receive("session.challenge");
      if (body.audience !== this.options.audience || typeof body.nonce !== "string")
        throw new SfuError("PROOF_INVALID");
      const proof = await key.sign(grant.token, body.audience, body.nonce).catch(() => {
        throw new SfuError("GRANT_INVALID");
      });
      channel.send("session.join", this.id, {
        token: grant.token,
        proof,
        ...(operation === "cancel" ? { cancel: true } : {}),
      });
      this.firstSentAt ??= performance.now();
      const reply = await channel.receive("session.join", this.id);
      if (reply.status === "ok") return await receiveSession(channel, reply.body);
      if (reply.status !== "pending") throw new SfuError("BAD_REQUEST");
      channel.close();
      return { retryAfterMs: reply.retryAfterMs };
    } catch (error) {
      channel.close();
      throw error;
    } finally {
      stop.removeEventListener("abort", interrupt);
    }
  }
}
