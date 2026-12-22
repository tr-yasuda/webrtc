import assert from "node:assert/strict";
import { once } from "node:events";
import { test } from "node:test";
import { setTimeout as sleep } from "node:timers/promises";
import { createClient, SfuError } from "@webrtc/javascript-sdk";
import { start } from "./fixture.mjs";

test(
  "a second server cannot serve the same ledger on another port",
  { timeout: 30000 },
  async (t) => {
    const { secondServer, room } = await start(t);
    const duplicate = await secondServer();
    const [code] = await once(duplicate, "exit");
    assert.equal(code, 1);
    await room();
  },
);

test(
  "restart preserves a disconnected member's deadline and recovers a lost socket",
  { timeout: 110000 },
  async (t) => {
    const { origin, room, restart } = await start(t);
    const sockets = [];
    const NativeSocket = globalThis.WebSocket;
    globalThis.WebSocket = class extends NativeSocket {
      constructor(url, protocols) {
        super(url, { protocols, headers: { origin } });
        sockets.push(this);
      }
    };
    t.after(() => {
      globalThis.WebSocket = NativeSocket;
    });
    const { options, roomId, member } = await room();
    const first = await createClient(options).join(roomId);
    const second = await createClient(options).join(roomId);
    const getGrant = options.getGrant;
    options.getGrant = async () => {
      throw new SfuError("REAUTH_REQUIRED");
    };
    sockets[0].close();
    let saved;
    for (let i = 0; i < 100 && !saved; i++) {
      saved = (await member(first.memberId)).body.resumeUntil;
      if (!saved) await sleep(50);
    }
    assert.ok(saved && saved <= Math.floor(Date.now() / 1000) + 60);
    await restart();
    assert.equal((await member(first.memberId)).body.resumeUntil, saved);
    const recovered = (await member(second.memberId)).body.resumeUntil;
    assert.ok(recovered >= saved && recovered <= Math.floor(Date.now() / 1000) + 60);
    await sleep(Math.max(0, recovered * 1000 - Date.now()));
    for (const id of [first.memberId, second.memberId]) {
      let status;
      for (let i = 0; i < 100; i++) {
        status = (await member(id)).body;
        if (status.status === "ended") break;
        await sleep(50);
      }
      assert.equal(status.reason, "recoveryExpired");
    }
    options.getGrant = getGrant;
    const next = await createClient(options).join(roomId);
    assert.deepEqual(next.getState().members, [next.memberId]);
    await next.leave();
  },
);

test("a client that stops answering Ping enters recovery", { timeout: 40000 }, async (t) => {
  const { origin, room } = await start(t);
  const NativeSocket = globalThis.WebSocket;
  globalThis.WebSocket = class extends NativeSocket {
    constructor(url, protocols) {
      super(url, { protocols, headers: { origin } });
    }
  };
  t.after(() => {
    globalThis.WebSocket = NativeSocket;
  });
  const { options, roomId, member } = await room();
  const joined = await createClient(options).join(roomId);
  options.getGrant = async () => {
    throw new SfuError("REAUTH_REQUIRED");
  };
  // Node の自動 Pong も止めるため、クライアントのイベントループだけを停止する。
  Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 28000);
  const status = (await member(joined.memberId)).body;
  assert.equal(status.status, "active");
  assert.ok(status.resumeUntil > Math.floor(Date.now() / 1000));
});
