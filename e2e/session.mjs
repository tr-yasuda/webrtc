import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import { once } from "node:events";
import { setTimeout as sleep } from "node:timers/promises";
import { validate } from "../spec/protocol/registry.ts";
import { start } from "./fixture.mjs";
import { createClient, SfuError } from "@webrtc/javascript-sdk";

const NativeSocket = globalThis.WebSocket;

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
    globalThis.WebSocket = class extends NativeSocket {
      constructor(url, protocols) {
        super(url, { protocols, headers: { origin } });
      }
    };
    t.after(() => {
      globalThis.WebSocket = NativeSocket;
    });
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
  await t.test("a delayed original join cannot prevent leave on the retry socket", async (t) => {
    const { roomId, options, member } = await room();
    let deliverOriginal;
    const sockets = [];
    const leaveIds = [];
    globalThis.WebSocket = class extends NativeSocket {
      constructor(url, protocols) {
        super(url, { protocols, headers: { origin } });
        sockets.push(this);
      }
      send(wire) {
        const message = JSON.parse(wire);
        if (message.op === "session.join" && this === sockets[0]) {
          deliverOriginal = () => super.send(wire);
          queueMicrotask(() => this.dispatchEvent(new Event("close")));
          return;
        }
        if (message.op === "session.leave") leaveIds.push(message.requestId);
        super.send(wire);
      }
      close() {
        if (this !== sockets[0]) super.close();
      }
    };
    t.after(() => {
      globalThis.WebSocket = NativeSocket;
      for (const socket of sockets) NativeSocket.prototype.close.call(socket);
    });
    const joined = await createClient(options).join(roomId);
    const reply = once(sockets[0], "message");
    deliverOriginal();
    const [event] = await reply;
    assert.equal(JSON.parse(event.data).error?.code, "STALE_GENERATION");
    await joined.leave();
    assert.equal((await member(joined.memberId)).body.status, "ended");
    assert.equal(leaveIds.length, 1);
  });

  await t.test("joined clients see each other enter and leave", { timeout: 5000 }, async (t) => {
    globalThis.WebSocket = class extends NativeSocket {
      constructor(url, protocols) {
        super(url, { protocols, headers: { origin } });
      }
    };
    t.after(() => {
      globalThis.WebSocket = NativeSocket;
    });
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
      globalThis.WebSocket = class extends NativeSocket {
        constructor(url, protocols) {
          super(url, { protocols, headers: { origin } });
        }
      };
      t.after(() => {
        globalThis.WebSocket = NativeSocket;
      });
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
      globalThis.WebSocket = class extends NativeSocket {
        constructor(url, protocols) {
          super(url, { protocols, headers: { origin } });
        }
      };
      t.after(() => {
        globalThis.WebSocket = NativeSocket;
      });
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
      const sockets = [];
      globalThis.WebSocket = class extends NativeSocket {
        constructor(url, protocols) {
          super(url, { protocols, headers: { origin } });
          sockets.push(this);
        }
      };
      t.after(() => {
        globalThis.WebSocket = NativeSocket;
      });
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

  const traces = {
    normal: "joinedTest",
    lost: "responseLostTest",
    login: "responseLostTest",
    unknown: "responseLostTest",
    stale: "staleLeaveTest",
    leaveLost: "leaveResponseLostTest",
    cancelBefore: "canceledFirstTest",
    cancelAfter: "committedFirstTest",
    disconnected: "disconnectFirstTest",
  };
  for (const [scenario, traceName] of Object.entries(traces)) {
    await t.test(scenario, async (t) => {
      const { roomId, ledger, member, options } = await room();
      const abort = new AbortController();
      const sockets = [];
      const requests = [];
      const snapshots = [];
      let delayed;
      let originalMemberId;
      const lateReply = Promise.withResolvers();
      class Socket extends NativeSocket {
        constructor(url, protocols) {
          super(url, { protocols, headers: { origin } });
          sockets.push(this);
          this.addEventListener("message", (e) => {
            const message = JSON.parse(e.data);
            validate("ServerMessage", message);
            if (message.op === "session.snapshot") snapshots.push(message.body);
            if (this !== sockets[0] || scenario === "normal") return;
            if (scenario === "leaveLost") {
              if (message.op === "session.leave") {
                e.stopImmediatePropagation();
                this.dispatchEvent(new Event("close"));
              }
              return;
            }
            if (message.op === "session.challenge") return;
            e.stopImmediatePropagation();
            if (
              message.op === "session.leave" ||
              (message.op === "session.join" && scenario === "cancelBefore")
            ) {
              lateReply.resolve(message.error?.code);
              return;
            }
            if (message.op !== "session.join") return;
            originalMemberId = message.body.memberId;
            if (scenario === "disconnected") {
              this.release();
              return;
            }
            if (scenario === "cancelAfter") abort.abort();
            this.dispatchEvent(new Event("close"));
          });
        }
        send(wire) {
          const message = JSON.parse(wire);
          validate("ClientMessage", message);
          if (message.op === "session.join") {
            requests.push(message.requestId);
            if (scenario === "cancelBefore" && this === sockets[0]) {
              delayed = () => super.send(wire);
              queueMicrotask(() => abort.abort());
              return;
            }
          }
          super.send(wire);
        }
        close() {
          if (scenario === "normal" || this !== sockets[0]) super.close();
        }
        release() {
          super.close();
        }
      }
      globalThis.WebSocket = Socket;
      t.after(() => {
        globalThis.WebSocket = NativeSocket;
        for (const socket of sockets) socket.release();
      });
      const issue = options.getGrant;
      let grants = 0;
      options.getGrant = async (request) => {
        grants++;
        if (scenario === "login" && grants === 2) throw new SfuError("REAUTH_REQUIRED");
        if (scenario === "unknown" && grants === 2) {
          const expired = performance.now() + 120001;
          t.mock.method(performance, "now", () => expired);
          throw new SfuError("AUTH_UNAVAILABLE");
        }
        if (scenario === "lost" && grants === 2) throw new TypeError("fetch failed");
        if (scenario === "disconnected" && grants === 2) {
          for (let i = 0; i < 100; i++) {
            if ((await member(originalMemberId)).body.resumeUntil) break;
            await sleep(20);
          }
          assert.ok((await member(originalMemberId)).body.resumeUntil);
        }
        return issue(request);
      };
      const client = createClient(options);
      let pending = client.join(roomId, { signal: abort.signal });
      if (scenario === "login" || scenario === "unknown") {
        const code = scenario === "login" ? "REAUTH_REQUIRED" : "JOIN_OUTCOME_UNKNOWN";
        await assert.rejects(pending, { code });
        t.mock.restoreAll();
        pending = client.join(roomId);
      }
      if (scenario.startsWith("cancel")) {
        await assert.rejects(pending, { code: "ABORTED" });
        if (delayed) {
          delayed();
          assert.equal(await lateReply.promise, "NOT_FOUND");
          assert.equal(Object.keys(ledger().members).length, 0);
        } else {
          assert.equal((await member(originalMemberId)).body.status, "ended");
        }
      } else {
        const [joined, concurrent] = await Promise.all([pending, client.join(roomId)]);
        assert.equal(joined, concurrent);
        assert.equal(await client.join(roomId), joined);
        assert.equal(joined.getState().status, "joined");
        assert.equal(snapshots.at(-1).self.memberId, joined.memberId);
        assert.deepEqual(snapshots.at(-1).connections, []);
        assert.equal(snapshots.at(-1).placement, "idle");
        if (scenario === "stale") {
          sockets[0].send(
            JSON.stringify({
              type: "request",
              op: "session.leave",
              requestId: crypto.randomUUID(),
              body: {},
            }),
          );
          assert.equal(await lateReply.promise, "STALE_GENERATION");
        }
        if (traceName === "responseLostTest") {
          assert.equal(joined.memberId, originalMemberId);
          const closed = once(sockets[0], "close");
          sockets[0].release();
          await closed;
          await sleep(30);
        }
        assert.deepEqual(Object.keys(ledger().members), [joined.memberId]);
        assert.equal((await member(joined.memberId, 1)).status, 404);
        const active = (await member(joined.memberId)).body;
        validate("MemberStatus", active);
        assert.equal(active.status, "active");
        assert.equal(active.resumeUntil, null);
        await Promise.all([joined.leave(), joined.leave()]);
        assert.equal(joined.getState().status, "ended");
        assert.equal((await member(joined.memberId)).body.status, "ended");
      }
      assert.equal(requests.length, scenario === "normal" ? 1 : 2);
      assert.equal(new Set(requests).size, 1);
      const trace = JSON.parse(
        readFileSync(join(process.env.JOIN_TRACES, traceName + ".itf.json"), "utf8"),
      );
      const expected = trace.states.at(-1).ledger;
      const stored = ledger();
      const members = Object.values(stored.members);
      assert.equal(members.length, Number(expected.members["#bigint"]));
      assert.equal(stored.canceled.length > 0, expected.canceled);
      assert.equal(
        members.some((m) => m.reason !== null),
        expected.ended,
      );
      assert.equal(
        members.some((m) => m.resume_until !== null),
        expected.offline,
      );
      assert.equal(
        members.some((m) => m.owner !== 0),
        expected.owner["#bigint"] !== "0",
      );
    });
  }
});
