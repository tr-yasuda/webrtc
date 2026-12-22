import { identity } from "./proof.ts";
import { Channel, SfuError } from "./socket.ts";
export { SfuError };

type Options = {
  signalUrl: string;
  audience: string;
  getGrant(request: {
    purpose: "join";
    roomId: string;
    publicKey: JsonWebKey;
    signal: AbortSignal;
  }): Promise<{ token: string; expiresAt: number; signalUrl: string }>;
};

const delay = (ms: number) => new Promise<void>((resolve) => setTimeout(resolve, ms));
const retryable = new Set(["DISCONNECTED", "GRANT_EXPIRED", "INTERNAL_UNAVAILABLE", "AUTH_UNAVAILABLE"]);
type Session = { channel: Channel; memberId: string; members: string[] };
type Lookup = () => Promise<Session>;

async function exit(session: Session, lookup: Lookup) {
  const id = crypto.randomUUID();
  let channel: Channel | undefined = session.channel;
  for (;;) {
    try {
      if (!channel) {
        const result = await lookup();
        channel = result.channel;
        if (result.memberId !== session.memberId) throw new SfuError("BAD_REQUEST");
      }
      channel.send("session.leave", id, {});
      const reply = await channel.receive("session.leave", id);
      if (reply.status === "pending") {
        await delay(reply.retryAfterMs);
        continue;
      }
      if (
        reply.status !== "ok" ||
        reply.body.memberId !== session.memberId ||
        reply.body.status !== "ended"
      )
        throw new SfuError("BAD_REQUEST");
      channel.close();
      return reply.body.reason;
    } catch (e) {
      channel?.close();
      if (!(e instanceof SfuError)) throw e;
      if (e.code === "MEMBER_ENDED") return undefined;
      if (!retryable.has(e.code)) throw e;
      channel = undefined;
      await delay(250);
    }
  }
}

type State = {
  status: "joined" | "leaving" | "ended";
  endReason?: "left" | "revoked" | "recoveryExpired";
  members: readonly string[];
  publications: readonly never[];
  ownPublications: readonly never[];
  subscriptions: readonly never[];
};

function handle(session: Session, lookup: Lookup, finished: () => void) {
  const empty = Object.freeze([]);
  let state: State = Object.freeze({
    status: "joined",
    members: Object.freeze(session.members),
    publications: empty,
    ownPublications: empty,
    subscriptions: empty,
  });
  const listeners = new Set<(s: State) => void>();
  function update(next: State) {
    state = Object.freeze(next);
    for (const listener of [...listeners]) {
      try {
        listener(state);
      } catch (error) {
        queueMicrotask(() => {
          throw error;
        });
      }
    }
  }
  let leaving: Promise<void> | undefined;
  return {
    memberId: session.memberId,
    getState: () => state,
    watchState(listener: (s: State) => void) {
      listeners.add(listener);
      return () => {
        listeners.delete(listener);
      };
    },
    leave() {
      if (!leaving) {
        leaving = exit(session, lookup).then((endReason) => {
          finished();
          update({ ...state, status: "ended", members: empty, endReason });
        });
        update({ ...state, status: "leaving" });
      }
      return leaving;
    },
  };
}

async function enter(options: Options, roomId: string, signal: AbortSignal, finished: () => void) {
  const key = await identity();
  const request = crypto.randomUUID();
  let sent = false;
  let deadline = Infinity;
  async function connect(cancel: boolean, active: AbortSignal): Promise<Session> {
    const grant = await options.getGrant({
      purpose: "join",
      roomId,
      publicKey: key.publicKey,
      signal: active,
    });
    if (grant.signalUrl !== options.signalUrl) throw new SfuError("GRANT_INVALID");
    if (active.aborted) throw new SfuError("DISCONNECTED");
    const channel = new Channel(options.signalUrl);
    const abort = () => channel.close();
    active.addEventListener("abort", abort, { once: true });
    try {
      const { body } = await channel.receive("session.challenge");
      if (body.audience !== options.audience) throw new SfuError("GRANT_INVALID");
      const proof = await key.sign(grant.token, body.audience, body.nonce);
      if (!sent) deadline = performance.now() + 120000;
      if (!cancel && performance.now() >= deadline) throw new SfuError("JOIN_OUTCOME_UNKNOWN");
      channel.send("session.join", request, {
        token: grant.token,
        proof,
        ...(cancel && { cancel: true }),
      });
      sent = true;
      const reply = await channel.receive("session.join", request);
      if (reply.status === "pending") throw new SfuError("INTERNAL_UNAVAILABLE");
      const snapshot = (await channel.receive("session.snapshot")).body;
      if (
        reply.status !== "ok" ||
        snapshot.self.memberId !== reply.body.memberId ||
        snapshot.self.generation !== reply.body.generation ||
        snapshot.revision !== reply.body.revision
      )
        throw new SfuError("BAD_REQUEST");
      return { channel, memberId: reply.body.memberId, members: snapshot.members };
    } catch (e) {
      channel.close();
      throw e;
    } finally {
      active.removeEventListener("abort", abort);
    }
  }
  const lookup = () => connect(true, new AbortController().signal);
  let interval = 250;
  while (performance.now() < deadline) {
    if (signal.aborted && !sent) throw new SfuError("ABORTED");
    const cancel = signal.aborted;
    try {
      const session = await (cancel ? lookup() : connect(false, signal));
      if (!signal.aborted) return handle(session, lookup, finished);
      await exit(session, lookup);
      throw new SfuError("ABORTED");
    } catch (e) {
      if (signal.aborted && !sent) throw new SfuError("ABORTED");
      if (signal.aborted && !cancel) continue;
      if (!(e instanceof SfuError)) throw e;
      if (cancel && ["NOT_FOUND", "MEMBER_ENDED"].includes(e.code)) throw new SfuError("ABORTED");
      if (!sent || !retryable.has(e.code)) throw e;
    }
    await delay(Math.min(deadline - performance.now(), (interval * (1 + Math.random())) / 2));
    interval = Math.min(10000, interval * 2);
  }
  throw new SfuError("JOIN_OUTCOME_UNKNOWN");
}

export function createClient(options: Options) {
  if (new URL(options.signalUrl).protocol !== "wss:") throw new SfuError("BAD_REQUEST");
  const rooms = new Map<string, ReturnType<typeof enter>>();
  function join(
    roomId: string,
    { signal = new AbortController().signal } = {},
  ): ReturnType<typeof enter> {
    if (signal.aborted) return Promise.reject(new SfuError("ABORTED"));
    const existing = rooms.get(roomId);
    if (existing)
      return existing.then(async (room) => {
        if (room.getState().status === "joined") return room;
        await room.leave();
        return join(roomId, { signal });
      });
    const finished = () => {
      if (rooms.get(roomId) === pending) rooms.delete(roomId);
    };
    const pending = enter(options, roomId, signal, finished);
    rooms.set(roomId, pending);
    pending.catch(finished);
    return pending;
  }
  return { join };
}
