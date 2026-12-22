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
    if (state.status === "joined" && state.members.length === 2) void room.leave();
  });
  room.watchState((state) => {
    observed.push(state.status + state.members.length);
    expect(room.getState()).toBe(state);
  });
  channel.onSnapshot?.(2, ["me", "other"]);
  await room.leave();
  expect(observed).toEqual(["joined1", "joined2", "leaving2", "ended0"]);
});

test("a closing socket can only reconnect for leave and drains roster events", async () => {
  const channel: Session["channel"] = {
    send() {
      throw new SfuError("DISCONNECTED");
    },
    close() {
      channel.onDisconnect();
    },
    receive: vi.fn(),
    onSnapshot: vi.fn(),
    onDisconnect: vi.fn(),
  };
  const recovered: Session["channel"] = {
    send: vi.fn(),
    close: vi.fn(),
    onDisconnect: vi.fn(),
    onSnapshot: vi.fn(),
    receive: vi.fn().mockResolvedValue({
      status: "ok",
      body: { memberId: "m", status: "ended", reason: "left" },
    }),
  };
  const initialListener = recovered.onSnapshot;
  const session = { channel, memberId: "m", members: ["m"], revision: 1 };
  const connect = vi.fn().mockResolvedValue({ ...session, channel: recovered });
  const room = new Room(session, { connect }, vi.fn());
  const states: string[] = [];
  room.watchState((state) => states.push(state.status));
  await room.leave();
  expect(connect).toHaveBeenCalledExactlyOnceWith({ recoverForLeave: true });
  expect(recovered.onSnapshot).not.toBe(initialListener);
  expect(states).toEqual(["joined", "leaving", "ended"]);
});

test("retry requests from two login listeners resume one connection", async () => {
  const channel: Session["channel"] = {
    send: vi.fn(),
    close: vi.fn(),
    receive: vi.fn(),
    onSnapshot: vi.fn(),
    onDisconnect: vi.fn(),
  };
  const session = { channel, memberId: "m", members: ["m"], revision: 1 };
  const connect = vi
    .fn()
    .mockRejectedValueOnce(new SfuError("REAUTH_REQUIRED"))
    .mockResolvedValue(session);
  const room = new Room(session, { connect }, vi.fn());
  for (let i = 0; i < 2; i++) {
    room.watchState(({ status }) => {
      if (status === "reauthRequired") room.retryAuthentication();
    });
  }
  channel.onDisconnect();
  await vi.waitFor(() => expect(room.getState().status).toBe("joined"));
  expect(connect).toHaveBeenCalledTimes(2);
});

test("retrying leave after login keeps the original request and never rejoins", async () => {
  const send = vi.fn();
  const receive = vi
    .fn()
    .mockRejectedValueOnce(new SfuError("DISCONNECTED"))
    .mockResolvedValue({ status: "ok", body: { memberId: "me", status: "ended", reason: "left" } });
  const channel = { send, receive, close: vi.fn(), onDisconnect: vi.fn(), onSnapshot: vi.fn() };
  const session = { channel, memberId: "me", members: ["me"], revision: 1 };
  const connect = vi
    .fn()
    .mockRejectedValueOnce(new SfuError("REAUTH_REQUIRED"))
    .mockResolvedValue({ ...session, channel: { ...channel } });
  const room = new Room(session, { connect }, vi.fn());
  const states: string[] = [];
  room.watchState(({ status }) => states.push(status));
  await expect(room.leave()).rejects.toMatchObject({ code: "REAUTH_REQUIRED" });
  await room.leave();
  expect(send.mock.calls[1]).toEqual(send.mock.calls[0]);
  expect(connect.mock.calls).toEqual([[{ recoverForLeave: true }], [{ recoverForLeave: true }]]);
  expect(states).toEqual(["joined", "leaving", "ended"]);
});
