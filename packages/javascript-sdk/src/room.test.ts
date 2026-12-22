import { expect, test, vi } from "vitest";
import { Room } from "./room.js";
import type { Session } from "./join.js";
import { SfuError } from "./socket.js";

test("leave keeps looking up the same member after a temporary outage outlasts join", async () => {
  vi.useFakeTimers();
  try {
    const channel: Session["channel"] = {
      send: vi.fn(),
      receive: vi.fn(),
      close: vi.fn(),
      onSnapshot: vi.fn(),
      onDisconnect: vi.fn(),
    };
    channel.send = vi.fn(() => {
      throw new SfuError("DISCONNECTED");
    });
    const lookup = vi
      .fn()
      .mockRejectedValueOnce(new SfuError("JOIN_OUTCOME_UNKNOWN"))
      .mockRejectedValueOnce(new SfuError("MEMBER_ENDED"));
    const room = new Room(
      { channel, memberId: "member", revision: 1, members: ["member"] },
      { connect: lookup },
      vi.fn(),
    );
    await Promise.all([room.leave(), vi.advanceTimersByTimeAsync(500)]);
    expect(lookup).toHaveBeenCalledTimes(2);
    expect(room.getState().status).toBe("ended");
  } finally {
    vi.useRealTimers();
  }
});

test("leave inside a roster listener is queued until all listeners saw the roster", async () => {
  const channel: Session["channel"] = {
    send: vi.fn(),
    receive: vi.fn(),
    close: vi.fn(),
    onSnapshot: vi.fn(),
    onDisconnect: vi.fn(),
  };
  channel.receive = vi
    .fn()
    .mockResolvedValue({ status: "ok", body: { memberId: "me", status: "ended", reason: "left" } });
  const room = new Room(
    { channel, memberId: "me", revision: 1, members: ["me"] },
    { connect: vi.fn() },
    vi.fn(),
  );
  const observed: string[] = [];
  room.watchState((state) => {
    if (state.status === "joined") void room.leave();
  });
  room.watchState((state) => {
    observed.push(state.status);
    expect(room.getState()).toBe(state);
  });
  channel.onSnapshot?.(2, ["me", "other"]);
  await room.leave();
  expect(observed).toEqual(["joined", "leaving", "ended"]);
});
