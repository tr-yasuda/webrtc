import type { RoomState, RoomHandle } from "./index.js";
import { sleep, isRetryable, type JoinAttempt, type Session } from "./join.js";
import { SfuError } from "./socket.js";

export class Room implements RoomHandle {
  readonly memberId: string;
  private session: Session;
  private readonly attempt: JoinAttempt;
  private readonly clear: () => void;
  private state: RoomState;
  private leaving?: Promise<void>;
  private readonly listeners = new Set<(state: RoomState) => void>();

  constructor(session: Session, attempt: JoinAttempt, clear: () => void) {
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
  }

  getState() {
    return this.state;
  }

  watchState(listener: (state: RoomState) => void) {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  }

  private update(state: RoomState) {
    this.state = Object.freeze(state);
    const listeners = Array.from(this.listeners);
    for (const notify of listeners) {
      try {
        notify(this.state);
      } catch (error) {
        queueMicrotask(() => {
          throw error;
        });
      }
    }
  }

  leave() {
    if (!this.leaving) {
      this.leaving = this.confirmLeave()
        .then((endReason) => {
          this.clear();
          this.update({ ...this.state, status: "ended", members: Object.freeze([]), endReason });
        })
        .catch((error) => {
          this.leaving = undefined;
          throw error;
        });
      this.update({ ...this.state, status: "leaving" });
    }
    return this.leaving;
  }

  private async confirmLeave(): Promise<RoomState["endReason"]> {
    const requestId = crypto.randomUUID();
    let reconnect = false;
    for (;;) {
      try {
        if (reconnect) {
          this.session = await this.attempt.connect({ recoverForLeave: true });
          if (this.session.memberId !== this.memberId) throw new SfuError("BAD_REQUEST");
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
        if (!isRetryable(error)) throw error;
        reconnect = true;
        await sleep(250);
      }
    }
  }
}
