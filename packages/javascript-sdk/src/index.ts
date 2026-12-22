import { JoinAttempt } from "./join.js";
import { Room } from "./room.js";
import { SfuError } from "./socket.js";

export { SfuError };

export type GrantRequest = {
  purpose: "join";
  roomId: string;
  publicKey: JsonWebKey;
  signal: AbortSignal;
};
export type Grant = { token: string; expiresAt: number; signalUrl: string };
export type Options = {
  signalUrl: string;
  audience: string;
  getGrant(request: GrantRequest): Promise<Grant>;
};
export type RoomState = Readonly<{
  status: "joined" | "recovering" | "reauthRequired" | "leaving" | "ended";
  endReason?: "left" | "recoveryExpired" | "revoked";
  members: readonly string[];
  publications: readonly never[];
  ownPublications: readonly never[];
  subscriptions: readonly never[];
}>;

export interface RoomHandle {
  readonly memberId: string;
  getState(): RoomState;
  watchState(listener: (state: RoomState) => void): () => void;
  retryAuthentication(): void;
  leave(): Promise<void>;
}

export interface Client {
  join(roomId: string, options?: { signal?: AbortSignal }): Promise<RoomHandle>;
}

export function createClient(options: Options): Client {
  const rooms = new Map<string, Promise<RoomHandle>>();
  return {
    async join(roomId, { signal } = {}) {
      const existing = rooms.get(roomId);
      if (existing) {
        const room = await existing;
        if (room.getState().status !== "leaving" && room.getState().status !== "ended") return room;
        await room.leave();
        return this.join(roomId, { signal });
      }
      const attempt = new JoinAttempt(options, roomId);
      const clear = () => {
        if (rooms.get(roomId) === pending) rooms.delete(roomId);
      };
      const pending = attempt
        .connect({ signal })
        .then(async (session) => {
          const room = new Room(session, attempt, clear);
          if (signal?.aborted) {
            await room.leave();
            throw new SfuError("ABORTED");
          }
          return room;
        })
        .catch((error) => {
          clear();
          throw error;
        });
      rooms.set(roomId, pending);
      return pending;
    },
  };
}
