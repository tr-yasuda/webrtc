import assert from "node:assert/strict";
import { randomUUID as id } from "node:crypto";

export function checkMigration(definitions) {
  const viewer = id();
  const current = id();
  const candidate = id();
  const snapshot = {
    revision: 2,
    self: { memberId: viewer, status: "active", generation: 1, resumeUntil: null },
    permissions: { publish: false, subscribe: true },
    members: [viewer],
    publications: [],
    subscriptions: [],
    routes: [],
    placement: "active",
    connections: [
      { connectionId: current, generation: 1, attemptId: id(), phase: "active", purpose: "initial" },
      { connectionId: candidate, generation: 2, attemptId: id(), phase: "preparing",
        purpose: "migration", expiresAt: 100, iceServers: [] },
    ],
  };

  for (let publisher = 0; publisher < 16; publisher++) {
    const memberId = id();
    const source = id();
    const nextSource = id();
    snapshot.members.push(memberId);
    for (let track = 0; track < 4; track++) {
      const publicationId = id();
      const subscriptionId = id();
      snapshot.publications.push({
        memberId, publicationId, kind: "video", source: "camera", muted: false, mediaStatus: "flowing",
      });
      snapshot.subscriptions.push({ publicationId, subscriptionId });
      for (const [publisherConnectionId, subscriberConnectionId, phase] of [
        [source, current, "active"],
        [source, candidate, "preparing"],
        [nextSource, current, "preparing"],
      ]) {
        snapshot.routes.push({
          routeId: id(), subscriptionId, publisherConnectionId, subscriberConnectionId,
          phase, mediaStatus: "flowing",
        });
      }
    }
  }

  const event = { type: "event", op: "session.snapshot", body: snapshot };
  assert.ok(definitions.get("ServerMessage")(event));
  const bindings = snapshot.routes.filter(r => r.subscriberConnectionId === current)
    .map(({ routeId, subscriptionId }, index) => ({ routeId, subscriptionId, mid: String(index) }));
  assert.equal(bindings.length, 128);
  // Only envelope size is under test. The SDP parser runs in the WebRTC adapter.
  const body = { connectionId: current, negotiationId: id(), bindings, sdp: "x".repeat(160286) };
  const offer = { type: "request", op: "negotiation.offer", requestId: id(), body };
  assert.ok(definitions.get("ClientMessage")(offer));
  const answer = {
    type: "response", op: offer.op, requestId: offer.requestId, status: "ok",
    body: { connectionId: current, negotiationId: body.negotiationId, sdp: "x".repeat(181907) },
  };
  assert.ok(definitions.get("ServerMessage")(answer));
  for (const message of [event, offer, answer]) {
    assert.ok(Buffer.byteLength(JSON.stringify(message)) <= 1024 * 1024);
  }
  snapshot.routes.push({ ...snapshot.routes[0], routeId: id() });
  assert.equal(definitions.get("Snapshot")(snapshot), false);
}
