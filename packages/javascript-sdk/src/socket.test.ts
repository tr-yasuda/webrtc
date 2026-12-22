import { expect, test, vi } from "vitest";
import { Channel } from "./socket.js";

function socket() {
  let deliver!: (message: object | string) => void;
  class Socket {
    close = vi.fn();
    protocol = "sfu.v1";
    onmessage?: (event: MessageEvent) => void;

    constructor() {
      deliver = (message) =>
        this.onmessage?.(
          new MessageEvent("message", {
            data: typeof message === "string" ? message : JSON.stringify(message),
          }),
        );
    }
  }
  vi.stubGlobal("WebSocket", Socket);
  const channel = new Channel("wss://session.example/v1/signal");
  return { channel, deliver };
}

test("an invalid join result is rejected before it reaches Room", async () => {
  try {
    const { channel, deliver } = socket();
    const requestId = crypto.randomUUID();
    deliver({
      type: "response",
      op: "session.join",
      requestId,
      status: "ok",
      body: { memberId: "not-a-uuid", revision: -1, generation: 0, extra: true },
    });
    await expect(channel.receive("session.join", requestId)).rejects.toMatchObject({
      code: "BAD_REQUEST",
    });
  } finally {
    vi.unstubAllGlobals();
  }
});

test("a roster queued after the initial snapshot cannot replace the leave response", async () => {
  try {
    const { channel, deliver } = socket();
    const me = crypto.randomUUID();
    const other = crypto.randomUUID();
    const snapshot = (revision: number, members: string[]) => ({
      type: "event",
      op: "session.snapshot",
      body: {
        revision,
        members,
        self: { memberId: me, status: "active", generation: 0, resumeUntil: null },
        permissions: { publish: true, subscribe: true },
        publications: [],
        subscriptions: [],
        placement: "idle",
        connections: [],
        routes: [],
      },
    });
    deliver(snapshot(1, [me, other]));
    deliver(snapshot(2, [me]));
    await channel.receive("session.snapshot");
    const listener = vi.fn();
    channel.onSnapshot = listener;
    expect(listener).toHaveBeenCalledWith(2, [me]);
    const requestId = crypto.randomUUID();
    deliver({
      type: "response",
      op: "session.leave",
      requestId,
      status: "ok",
      revision: 3,
      body: { memberId: me, generation: 0, status: "ended", reason: "left" },
    });
    await expect(channel.receive("session.leave", requestId)).resolves.toMatchObject({
      status: "ok",
    });
  } finally {
    vi.unstubAllGlobals();
  }
});

test("an escaped duplicate key in a nested server object is rejected", async () => {
  try {
    const { channel, deliver } = socket();
    const wire = String.raw`{"type":"event","op":"session.challenge","body":{"audience":"first","aud\u0069ence":"second","nonce":"${"a".repeat(43)}"}}`;
    deliver(wire);
    await expect(channel.receive("session.challenge")).rejects.toMatchObject({
      code: "BAD_REQUEST",
    });
  } finally {
    vi.unstubAllGlobals();
  }
});
