import assert from "node:assert/strict";
import { once } from "node:events";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { setTimeout as sleep } from "node:timers/promises";
import { createClient, SfuError } from "@webrtc/javascript-sdk";
import { validate } from "../spec/protocol/registry.ts";

function observeSession(t, origin, { lose, onLoss, delayJoin } = {}) {
  const NativeSocket = globalThis.WebSocket;
  const sockets = [];
  const requests = [];
  const snapshots = [];
  const leaveIds = [];
  const lateReply = Promise.withResolvers();
  globalThis.WebSocket = class extends NativeSocket {
    constructor(url, protocols) {
      super(url, { protocols, headers: { origin } });
      sockets.push(this);
      this.addEventListener("message", (event) => {
        const message = JSON.parse(event.data);
        validate("ServerMessage", message);
        if (message.op === "session.snapshot") snapshots.push(message.body);
        if (this !== sockets[0] || message.op === "session.challenge") return;
        if (delayJoin || this.lost) {
          event.stopImmediatePropagation();
          if (message.type === "response") lateReply.resolve(message.error?.code);
        } else if (message.op === lose) {
          event.stopImmediatePropagation();
          this.lost = message.body;
          onLoss?.(this);
          this.dispatchEvent(new Event("close"));
        }
      });
    }
    send(wire) {
      const message = JSON.parse(wire);
      validate("ClientMessage", message);
      if (message.op === "session.join") {
        requests.push({
          id: message.requestId,
          operation: message.body.cancel ? "cancel" : "join",
        });
        if (this === sockets[0] && delayJoin) return delayJoin(() => super.send(wire), this);
      }
      if (message.op === "session.leave") leaveIds.push(message.requestId);
      super.send(wire);
    }
    // SDK に切断を通知したあとも、最初の接続で遅延した要求を送れるようにする。
    close() {
      if (this !== sockets[0] || (!this.lost && !delayJoin)) super.close();
    }
    release() {
      super.close();
    }
  };
  t.after(() => {
    globalThis.WebSocket = NativeSocket;
    for (const socket of sockets) {
      // 失敗したケースの接続を閉じると、SDK が次のケースの WebSocket で復旧を始める。
      socket.onclose = socket.onerror = null;
      socket.release();
    }
  });
  return { sockets, requests, snapshots, leaveIds, lateReply: lateReply.promise };
}

function assertOutcome({ ledger, requests, keys }, traceName, operations) {
  assert.deepEqual(
    requests.map((request) => request.operation),
    operations,
  );
  assert.ok(keys.length > 0);
  for (const key of keys.slice(1)) assert.deepEqual(key, keys[0]);
  assert.equal(new Set(requests.map((request) => request.id)).size, 1);
  const trace = JSON.parse(
    readFileSync(join(process.env.JOIN_TRACES, traceName + ".itf.json"), "utf8"),
  );
  const expected = trace.states.at(-1).ledger;
  const { members: records, joins } = ledger();
  const members = Object.values(records);
  assert.equal(members.length, Number(expected.members["#bigint"]));
  assert.equal(joins.length, 1);
  assert.equal(joins[0].canceled, expected.canceled);
  const ended = members.some((member) => member.reason !== null);
  const offline = members.some((member) => member.resume_until !== null);
  const hasOwner = members.some((member) => member.owner !== 0);
  assert.equal(ended, expected.ended);
  assert.equal(offline, expected.offline);
  assert.equal(hasOwner, expected.owner["#bigint"] !== "0");
}

async function joinShared(session) {
  const { join, snapshots } = session;
  const [joined, concurrent] = await Promise.all([join(), join()]);
  assert.equal(joined, concurrent);
  assert.equal(await join(), joined);
  assert.equal(joined.getState().status, "joined");
  const snapshot = snapshots.at(-1);
  assert.equal(snapshot.self.memberId, joined.memberId);
  assert.deepEqual(snapshot.connections, []);
  assert.deepEqual(snapshot.placement, "idle");
  return joined;
}

async function assertSharedLeave(session, joined) {
  const { member, ledger } = session;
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

export async function testJoinOutcomes(t, { origin, room }) {
  async function open(t, fault = {}) {
    const { roomId, ledger, member, options } = await room();
    const wire = observeSession(t, origin, fault);
    const issue = options.getGrant;
    const keys = [];
    options.getGrant = async (request) => {
      keys.push(request.publicKey);
      if (keys.length === 2 && fault.retryGrant) {
        return fault.retryGrant({ original: wire.sockets[0], member, issue: () => issue(request) });
      }
      return issue(request);
    };
    const client = createClient(options);
    return { ...wire, ledger, member, keys, join: (signal) => client.join(roomId, { signal }) };
  }

  await t.test("parallel joins share one member and leave once", async (t) => {
    const session = await open(t);
    const joined = await joinShared(session);
    await assertSharedLeave(session, joined);
    assertOutcome(session, "joinedTest", ["join"]);
  });

  async function recoverAndLeave(session) {
    const joined = await joinShared(session);
    const [original] = session.sockets;
    assert.equal(joined.memberId, original.lost.memberId);
    const closed = once(original, "close");
    original.release();
    await closed;
    await sleep(30);
    await assertSharedLeave(session, joined);
    assertOutcome(session, "responseLostTest", ["join", "join"]);
  }

  await t.test("a lost grant during join lookup retries the same request", async (t) => {
    const session = await open(t, {
      lose: "session.join",
      retryGrant() {
        throw new TypeError("fetch failed");
      },
    });
    await recoverAndLeave(session);
  });

  await t.test("a null grant after a lost reply keeps the original join and key", async (t) => {
    const session = await open(t, { lose: "session.join", retryGrant: () => null });
    await recoverAndLeave(session);
  });

  await t.test("login resumes the original join after its reply is lost", async (t) => {
    const session = await open(t, {
      lose: "session.join",
      retryGrant() {
        throw new SfuError("REAUTH_REQUIRED");
      },
    });
    await assert.rejects(session.join(), { code: "REAUTH_REQUIRED" });
    const [original] = session.ledger().joins;
    assert.ok(Number.isSafeInteger(original.applied_at));
    await recoverAndLeave(session);
    assert.equal(session.ledger().joins[0].applied_at, original.applied_at);
  });

  await t.test("a new lookup after the deadline keeps the original member", async (t) => {
    const session = await open(t, {
      lose: "session.join",
      retryGrant() {
        const now = performance.now.bind(performance);
        t.mock.method(performance, "now", () => now() + 120001);
        throw new SfuError("AUTH_UNAVAILABLE");
      },
    });
    await assert.rejects(session.join(), { code: "JOIN_OUTCOME_UNKNOWN" });
    await recoverAndLeave(session);
  });

  await t.test("a delayed original join cannot prevent leave on the retry socket", async (t) => {
    let deliverOriginal;
    const session = await open(t, {
      delayJoin(send, socket) {
        deliverOriginal = send;
        queueMicrotask(() => socket.dispatchEvent(new Event("close")));
      },
    });
    const joined = await session.join();
    deliverOriginal();
    assert.equal(await session.lateReply, "STALE_GENERATION");
    await joined.leave();
    assert.equal((await session.member(joined.memberId)).body.status, "ended");
    assert.equal(session.leaveIds.length, 1);
    assertOutcome(session, "delayedJoinTest", ["join", "join"]);
  });

  await t.test("the previous socket cannot end the recovered session", async (t) => {
    const session = await open(t, { lose: "session.join" });
    const joined = await joinShared(session);
    session.sockets[0].send(
      JSON.stringify({
        type: "request",
        op: "session.leave",
        requestId: crypto.randomUUID(),
        body: {},
      }),
    );
    assert.equal(await session.lateReply, "STALE_GENERATION");
    await assertSharedLeave(session, joined);
    assertOutcome(session, "staleLeaveTest", ["join", "join"]);
  });

  await t.test("a lost leave reply is confirmed without rejoining", async (t) => {
    const session = await open(t, { lose: "session.leave" });
    const joined = await joinShared(session);
    await assertSharedLeave(session, joined);
    assertOutcome(session, "leaveResponseLostTest", ["join", "cancel"]);
  });

  await t.test("cancel before commit prevents a delayed join", async (t) => {
    const abort = new AbortController();
    let deliver;
    const session = await open(t, {
      delayJoin(send) {
        deliver = send;
        queueMicrotask(() => abort.abort());
      },
    });
    await assert.rejects(session.join(abort.signal), { code: "ABORTED" });
    deliver();
    assert.equal(await session.lateReply, "NOT_FOUND");
    assertOutcome(session, "canceledFirstTest", ["join", "cancel"]);
  });

  await t.test("cancel after commit ends the original member", async (t) => {
    const abort = new AbortController();
    const session = await open(t, { lose: "session.join", onLoss: () => abort.abort() });
    await assert.rejects(session.join(abort.signal), { code: "ABORTED" });
    assert.equal((await session.member(session.sockets[0].lost.memberId)).body.status, "ended");
    assertOutcome(session, "committedFirstTest", ["join", "cancel"]);
  });

  await t.test("login after cancellation only resumes the cancellation lookup", async (t) => {
    const abort = new AbortController();
    const session = await open(t, {
      lose: "session.join",
      onLoss: () => abort.abort(),
      retryGrant() {
        throw new SfuError("REAUTH_REQUIRED");
      },
    });
    await assert.rejects(session.join(abort.signal), { code: "REAUTH_REQUIRED" });
    await assert.rejects(session.join(), { code: "ABORTED" });
    assert.equal((await session.member(session.sockets[0].lost.memberId)).body.status, "ended");
    assertOutcome(session, "committedFirstTest", ["join", "cancel"]);
  });

  await t.test("join recovers after the server records the disconnect", async (t) => {
    const session = await open(t, {
      lose: "session.join",
      onLoss: (socket) => socket.release(),
      async retryGrant({ original, member, issue }) {
        for (let i = 0; i < 100; i++) {
          if ((await member(original.lost.memberId)).body.resumeUntil) return issue();
          await sleep(20);
        }
        assert.ok((await member(original.lost.memberId)).body.resumeUntil);
        return issue();
      },
    });
    const joined = await joinShared(session);
    await assertSharedLeave(session, joined);
    assertOutcome(session, "disconnectFirstTest", ["join", "join"]);
  });
}
