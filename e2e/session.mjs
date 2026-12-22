import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import { once } from "node:events";
import { setTimeout as sleep } from "node:timers/promises";
import { validate } from "../spec/protocol/registry.ts";
import { start } from "./fixture.mjs";
import { createClient } from "@webrtc/javascript-sdk";

const NativeSocket = globalThis.WebSocket;

test("Room → grant → WSS → snapshot → leave", { timeout: 60000 }, async (t) => {
  const { origin, room } = await start(t);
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
  const traces = {
    normal: "joinedTest",
    lost: "responseLostTest",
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
      const client = createClient(options);
      const pending = client.join(roomId, { signal: abort.signal });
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
        if (scenario === "lost") {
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
