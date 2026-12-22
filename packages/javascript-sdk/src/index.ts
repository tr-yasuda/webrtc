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

async function waitForShared<T>(operation: Promise<T>, signal?: AbortSignal): Promise<T> {
  if (!signal) return operation;
  if (signal.aborted) throw new SfuError("ABORTED");
  const canceled = Promise.withResolvers<never>();
  const abort = () => canceled.reject(new SfuError("ABORTED"));
  signal.addEventListener("abort", abort);
  try {
    return await Promise.race([operation, canceled.promise]);
  } finally {
    signal.removeEventListener("abort", abort);
  }
}

type RoomEntry =
  | { status: "shared"; room: Promise<RoomHandle> }
  | { status: "unresolved"; attempt: JoinAttempt; intent: "join" | "cancel" };

export function createClient(options: Options): Client {
  const rooms = new Map<string, RoomEntry>();

  async function join(
    roomId: string,
    { signal }: { signal?: AbortSignal } = {},
  ): Promise<RoomHandle> {
    if (signal?.aborted) throw new SfuError("ABORTED");
    const existing = rooms.get(roomId);
    if (existing?.status === "shared") {
      const room = await waitForShared(existing.room, signal);
      if (signal?.aborted) throw new SfuError("ABORTED");
      const { status } = room.getState();
      if (status !== "leaving" && status !== "ended") return room;
      await waitForShared(room.leave(), signal);
      return join(roomId, { signal });
    }

    const attempt = existing?.attempt ?? new JoinAttempt(options, roomId);
    const request =
      existing?.intent === "cancel"
        ? { intent: "cancel" as const }
        : { intent: "join" as const, signal };
    const clear = () => {
      if (rooms.get(roomId) === entry) rooms.delete(roomId);
    };
    const pending = attempt.connect(request).then(async (session) => {
      const room = new Room(session, attempt, clear);
      if (request.intent === "join" && !signal?.aborted) return room;
      await room.leave();
      throw new SfuError("ABORTED");
    });
    const entry: RoomEntry = { status: "shared", room: pending };
    rooms.set(roomId, entry);
    try {
      return await pending;
    } catch (error) {
      if (rooms.get(roomId) !== entry) throw error;
      if (attempt.needsLookup(error)) {
        const intent = signal?.aborted ? "cancel" : request.intent;
        rooms.set(roomId, { status: "unresolved", attempt, intent });
      } else {
        rooms.delete(roomId);
      }
      throw error;
    }
  }

  return { join };
}
