import assert from "node:assert/strict";
import { test } from "node:test";
import { validate } from "../spec/protocol/registry.ts";
import { testJoinOutcomes } from "./join-outcomes.mjs";
import { start } from "./fixture.mjs";
import { createClient, SfuError } from "@webrtc/javascript-sdk";

const NativeSocket = globalThis.WebSocket;

function useAppOrigin(t, origin) {
  const sockets = [];
  globalThis.WebSocket = class extends NativeSocket {
    constructor(url, protocols) {
      super(url, { protocols, headers: { origin } });
      sockets.push(this);
    }
  };
  t.after(() => {
    globalThis.WebSocket = NativeSocket;
    for (const socket of sockets) {
      socket.onclose = socket.onerror = null;
      socket.close();
    }
  });
  return sockets;
}

test("Room → grant → WSS → snapshot → leave", { timeout: 60000 }, async (t) => {
  const { origin, room, api } = await start(t);

  await t.test(
    "management credentials accept case-insensitive Bearer and multiple spaces",
    async () => {
      const result = await api("", {}, 0, crypto.randomUUID(), "bearer  ");
      assert.equal(result.status, 201);
      validate("Room", result.body);
    },
  );

  await t.test("invalid management requests use the documented JSON error", async () => {
    const invalid = { status: 400, body: { error: { code: "BAD_REQUEST" } } };
    assert.deepEqual(await api("", { unexpected: true }), invalid);
    assert.deepEqual(await api("/not-a-room/grants", {}), invalid);
    const { roomId } = await room();
    assert.deepEqual(await api("/" + roomId + "/grants", {}), invalid);
    assert.deepEqual(
      await api("/" + roomId + "/members/00000000-0000-0000-0000-000000000000"),
      invalid,
    );
  });

  await t.test("join waits for leave before creating a new Member", async (t) => {
    useAppOrigin(t, origin);
    const { roomId, options } = await room();
    const client = createClient(options);
    const first = await client.join(roomId);
    const leaving = first.leave();
    const second = await client.join(roomId);
    await leaving;
    assert.notEqual(first.memberId, second.memberId);
    await second.leave();
  });
  await t.test("the management API challenges missing credentials", async () => {
    const result = await fetch(origin + "/v1/rooms", {
      method: "POST",
      headers: { "content-type": "application/json", "idempotency-key": crypto.randomUUID() },
      body: "{}",
    });
    assert.equal(result.status, 401);
    assert.equal(result.headers.get("www-authenticate"), "Bearer");
    assert.deepEqual(await result.json(), { error: { code: "UNAUTHENTICATED" } });
  });

  await t.test("joined clients see each other enter and leave", { timeout: 5000 }, async (t) => {
    useAppOrigin(t, origin);
    const { roomId, options } = await room();
    const first = await createClient(options).join(roomId);
    const arrived = Promise.withResolvers();
    const stop = first.watchState((state) => {
      if (state.members.length === 2) arrived.resolve(state);
    });
    const second = await createClient(options).join(roomId);
    assert.deepEqual((await arrived.promise).members, second.getState().members);
    stop();
    const left = Promise.withResolvers();
    second.watchState((state) => {
      if (state.members.length === 1) left.resolve(state);
    });
    await first.leave();
    assert.deepEqual((await left.promise).members, [second.memberId]);
    await second.leave();
  });

  await t.test(
    "leave confirms the committed result even with a large participation history",
    async (t) => {
      useAppOrigin(t, origin);
      const { roomId, options, member, storeEnded } = await room();
      // 終了済みの行だけで etcd クライアントの 4 MiB の受信上限を超える。
      for (let count = 100; count <= 18000; count += 100) {
        await storeEnded(
          Array.from({ length: 100 }, () => crypto.randomUUID()),
          count * 2,
        );
      }
      const joined = await createClient(options).join(roomId);
      assert.deepEqual(joined.getState().members, [joined.memberId]);
      // 台帳で退出が確定し、応答だけが失われた時点から再送する。
      await storeEnded([joined.memberId], 36002);
      assert.equal((await member(joined.memberId)).body.reason, "left");
      await joined.leave();
      assert.equal(joined.getState().status, "ended");
    },
  );

  await t.test(
    "a roster catches up after the commit notification is lost",
    { timeout: 22000 },
    async (t) => {
      useAppOrigin(t, origin);
      const { roomId, options, storeEnded } = await room();
      const first = await createClient(options).join(roomId);
      const second = await createClient(options).join(roomId);
      assert.equal(second.getState().members.length, 2);
      const updated = Promise.withResolvers();
      second.watchState((state) => {
        if (state.members.length === 1) updated.resolve(state.members);
      });
      await storeEnded([first.memberId], 3);
      assert.deepEqual(await updated.promise, [second.memberId]);
      await second.leave();
    },
  );

  await t.test(
    "a closed socket recovers the same Member and evicts an ended handle",
    { timeout: 7000 },
    async (t) => {
      const sockets = useAppOrigin(t, origin);
      const { options, roomId, storeEnded } = await room();
      const grant = options.getGrant;
      let signedIn = true;
      options.getGrant = async (request) => {
        if (!signedIn) throw new SfuError("REAUTH_REQUIRED");
        return grant(request);
      };
      const client = createClient(options);
      const joined = await client.join(roomId);
      const login = Promise.withResolvers();
      const recovered = Promise.withResolvers();
      const ended = Promise.withResolvers();
      const states = [];
      joined.watchState(({ status }) => {
        states.push(status);
        if (status === "reauthRequired") login.resolve();
        if (status === "joined" && states.length > 1) recovered.resolve();
        if (status === "ended") ended.resolve();
      });
      signedIn = false;
      sockets[0].close();
      await login.promise;
      signedIn = true;
      joined.retryAuthentication();
      joined.retryAuthentication();
      await recovered.promise;
      assert.equal(sockets.length, 2);
      assert.equal(await client.join(roomId), joined);
      await storeEnded([joined.memberId], 2);
      sockets[1].close();
      await ended.promise;
      assert.deepEqual(states, [
        "joined",
        "recovering",
        "reauthRequired",
        "recovering",
        "joined",
        "recovering",
        "ended",
      ]);
      const next = await client.join(roomId);
      assert.notEqual(next.memberId, joined.memberId);
      await next.leave();
    },
  );

  await t.test(
    "pending Join closes the socket and waits before a fresh challenge",
    { timeout: 5000 },
    async (t) => {
      const { roomId, options } = await room();
      const requests = [];
      const sockets = [];
      globalThis.WebSocket = class extends NativeSocket {
        constructor(url, protocols) {
          super(url, { protocols, headers: { origin } });
          sockets.push(this);
        }
        send(wire) {
          const request = JSON.parse(wire);
          if (request.op === "session.join") {
            requests.push({ id: request.requestId, at: performance.now() });
            if (requests.length === 1) {
              const reply = {
                type: "response",
                op: request.op,
                requestId: request.requestId,
                status: "pending",
                retryAfterMs: 500,
              };
              this.dispatchEvent(new MessageEvent("message", { data: JSON.stringify(reply) }));
              return;
            }
          }
          super.send(wire);
        }
      };
      t.after(() => {
        globalThis.WebSocket = NativeSocket;
        for (const socket of sockets) socket.close();
      });
      const joined = await createClient(options).join(roomId);
      assert.equal(sockets.length, 2);
      assert.equal(sockets[0].readyState, NativeSocket.CLOSED);
      assert.equal(requests[0].id, requests[1].id);
      assert.ok(requests[1].at - requests[0].at >= 500);
      await joined.leave();
    },
  );

  await testJoinOutcomes(t, { origin, room });
});
