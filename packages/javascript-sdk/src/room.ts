import type { RoomState, RoomHandle } from "./index.js";
import { sleep, isRetryable, type JoinAttempt, type Session } from "./join.js";
import { SfuError } from "./socket.js";

export class Room implements RoomHandle {
  readonly memberId: string;
  private session: Session;
  private readonly attempt: Pick<JoinAttempt, "connect">;
  private readonly clear: () => void;
  private state: RoomState;
  private recovery?: AbortController;
  private leaving?: Promise<void>;
  private leaveRequestId?: string;
  private readonly pending: Array<() => void> = [];
  private readonly listeners = new Set<(state: RoomState) => void>();

  constructor(session: Session, attempt: Pick<JoinAttempt, "connect">, clear: () => void) {
    this.session = session;
    this.memberId = session.memberId;
    this.attempt = attempt;
    this.clear = clear;
    const empty = Object.freeze([]);
    this.state = Object.freeze({
      status: "joined",
      members: Object.freeze(session.members),
      publications: empty,
      ownPublications: empty,
      subscriptions: empty,
    });
    this.observe(session);
  }

  private observe(session: Session) {
    session.channel.onDisconnect = () => {
      if (this.session === session && !this.leaving && this.state.status === "joined")
        void this.recover();
    };
    let revision = session.revision;
    session.channel.onSnapshot = (next, members) => {
      if (this.session !== session || this.state.status !== "joined" || next <= revision) return;
      if (!members.includes(this.memberId)) {
        session.channel.close();
        return;
      }
      revision = next;
      this.update({ ...this.state, members: Object.freeze(members) });
    };
  }

  private async recover() {
    if (this.recovery || this.leaving) return;
    const controller = new AbortController();
    this.recovery = controller;
    this.update({ ...this.state, status: "recovering" });
    while (!controller.signal.aborted) {
      try {
        const session = await this.attempt.connect({ recovering: true, signal: controller.signal });
        if (controller.signal.aborted || session.memberId !== this.memberId) {
          session.channel.close();
          if (controller.signal.aborted) return;
          throw new SfuError("BAD_REQUEST");
        }
        this.recovery = undefined;
        this.session = session;
        this.update({ ...this.state, status: "joined", members: Object.freeze(session.members) });
        this.observe(session);
        return;
      } catch (error) {
        if (controller.signal.aborted) return;
        if (error instanceof SfuError && error.code === "MEMBER_ENDED") {
          this.clear();
          this.update({ ...this.state, status: "ended", members: Object.freeze([]) });
          return;
        }
        if (error instanceof SfuError && error.code === "JOIN_OUTCOME_UNKNOWN") continue;
        this.recovery = undefined;
        this.update({ ...this.state, status: "reauthRequired" });
        return;
      }
    }
  }

  retryAuthentication() {
    if (this.state.status === "reauthRequired" && !this.leaving) void this.recover();
  }

  getState() {
    return this.state;
  }

  watchState(listener: (state: RoomState) => void) {
    this.enqueue(() => {
      this.listeners.add(listener);
      this.notify(listener);
    });
    return () => {
      this.enqueue(() => this.listeners.delete(listener));
    };
  }

  private notify(listener: (state: RoomState) => void) {
    try {
      listener(this.state);
    } catch (error) {
      queueMicrotask(() => {
        throw error;
      });
    }
  }

  private enqueue(action: () => void) {
    if (this.pending.push(action) > 1) return;
    while (this.pending.length) {
      this.pending[0]();
      this.pending.shift();
    }
  }

  private update(state: RoomState) {
    this.enqueue(() => {
      this.state = Object.freeze(state);
      for (const listener of this.listeners) this.notify(listener);
    });
  }

  leave() {
    if (this.state.status === "ended") return Promise.resolve();
    if (!this.leaving) {
      const retry = this.leaveRequestId !== undefined;
      this.leaveRequestId ??= crypto.randomUUID();
      const requestId = this.leaveRequestId;
      this.leaving = Promise.resolve()
        .then(() => this.confirmLeave(requestId, retry))
        .then((endReason) => {
          this.clear();
          this.update({ ...this.state, status: "ended", members: Object.freeze([]), endReason });
        })
        .catch((error) => {
          this.leaving = undefined;
          throw error;
        });
      this.recovery?.abort();
      if (!retry) this.update({ ...this.state, status: "leaving" });
    }
    return this.leaving;
  }

  private async confirmLeave(
    requestId: string,
    reconnect: boolean,
  ): Promise<RoomState["endReason"]> {
    for (;;) {
      try {
        if (reconnect) {
          this.session = await this.attempt.connect({ recoverForLeave: true });
          if (this.session.memberId !== this.memberId) throw new SfuError("BAD_REQUEST");
          this.observe(this.session);
          reconnect = false;
        }
        const { channel } = this.session;
        channel.send("session.leave", requestId, {});
        const reply = await channel.receive("session.leave", requestId);
        if (reply.status === "pending") {
          await sleep(reply.retryAfterMs);
          continue;
        }
        if (
          reply.status !== "ok" ||
          reply.body.memberId !== this.memberId ||
          reply.body.status !== "ended"
        )
          throw new SfuError("BAD_REQUEST");
        channel.close();
        return reply.body.reason;
      } catch (error) {
        this.session.channel.close();
        if (error instanceof SfuError && error.code === "MEMBER_ENDED") return undefined;
        const needsLookup =
          error instanceof SfuError &&
          (error.code === "STALE_GENERATION" || error.code === "JOIN_OUTCOME_UNKNOWN");
        if (!needsLookup && !isRetryable(error)) throw error;
        reconnect = true;
        const minimum = error instanceof SfuError ? (error.retryAfterMs ?? 0) : 0;
        await sleep(Math.max(250, minimum));
      }
    }
  }
}
