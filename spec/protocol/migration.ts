import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { readSnapshot, type MigrationSnapshot } from "./migrationTrace.ts";
import { validate } from "./registry.ts";
import snapshotSchema from "./signaling/snapshot.schema.json" with { type: "json" };
import negotiation from "./signaling/negotiation.schema.json" with { type: "json" };

function checkLimits(model: MigrationSnapshot) {
  const { bounds } = model;
  const fields = snapshotSchema.$defs.Snapshot.properties;
  assert.equal(fields.members.maxItems, bounds.members);
  assert.equal(fields.publications.maxItems, bounds.publications);
  assert.equal(fields.subscriptions.maxItems, bounds.subscriptions);
  assert.equal(fields.routes.maxItems, model.routes.length);
  const request = negotiation.$defs.NegotiationOfferRequest.properties.body.properties;
  assert.equal(request.bindings.maxItems, bounds.sections);
  assert.equal(request.sdp.maxLength, bounds.bytes);
  assert.equal(
    negotiation.$defs.NegotiationOfferResult.properties.body.properties.sdp.maxLength,
    bounds.bytes,
  );
}

function migrationMessages(model: MigrationSnapshot) {
  const connections = new Map<number, string>();
  function connection(key: number): string {
    const existing = connections.get(key);
    if (existing) return existing;
    const id = randomUUID();
    connections.set(key, id);
    return id;
  }
  const viewer = randomUUID();
  const current = connection(model.current);
  const members = new Map(model.publishers.map((key) => [key, randomUUID()]));
  const publications = model.owners.map((owner) => ({
    memberId: members.get(owner),
    publicationId: randomUUID(),
    kind: "video",
    source: "camera",
    muted: false,
    mediaStatus: "flowing",
  }));
  const subscriptions = publications.map(({ publicationId }) => ({
    publicationId,
    subscriptionId: randomUUID(),
  }));
  const routes = model.routes.map(({ subscription, publisher, subscriber, phase }) => ({
    routeId: randomUUID(),
    subscriptionId: subscriptions[subscription].subscriptionId,
    publisherConnectionId: connection(publisher),
    subscriberConnectionId: connection(subscriber),
    phase,
    mediaStatus: "flowing",
  }));
  const snapshot = {
    revision: 2,
    self: { memberId: viewer, status: "active", generation: 1, resumeUntil: null },
    permissions: { publish: false, subscribe: true },
    members: [viewer, ...members.values()],
    publications,
    subscriptions,
    routes,
    placement: "active",
    connections: [
      {
        connectionId: current,
        generation: 1,
        attemptId: randomUUID(),
        phase: "active",
        purpose: "initial",
      },
      {
        connectionId: connection(model.candidate),
        generation: 2,
        attemptId: randomUUID(),
        phase: "preparing",
        purpose: "migration",
        expiresAt: 100,
        iceServers: [],
      },
    ],
  };
  const event = { type: "event", op: "session.snapshot", body: snapshot };
  const bindings = model.bindings.map((index, mid) => ({
    routeId: routes[index].routeId,
    subscriptionId: routes[index].subscriptionId,
    mid: String(mid),
  }));
  // SDP は acceptance.md の Chrome 159 での実測長に合わせる。構文は WebRTC アダプターで検査する。
  const body = {
    connectionId: current,
    negotiationId: randomUUID(),
    bindings,
    sdp: "x".repeat(160287),
  };
  const offer = { type: "request", op: "negotiation.offer", requestId: randomUUID(), body };
  const answer = {
    type: "response",
    op: offer.op,
    requestId: offer.requestId,
    status: "ok",
    body: { connectionId: current, negotiationId: body.negotiationId, sdp: "x".repeat(181907) },
  };
  return { event, offer, answer };
}

export function checkMigration(path: string) {
  const model = readSnapshot(path);
  checkLimits(model);
  const { event, offer, answer } = migrationMessages(model);
  validate("ServerMessage", event);
  validate("ClientMessage", offer);
  validate("ServerMessage", answer);
  for (const message of [event, offer, answer]) {
    const bytes = Buffer.byteLength(JSON.stringify(message));
    assert.ok(
      bytes <= model.bounds.bytes,
      `${message.op}: ${bytes} bytes exceeds ${model.bounds.bytes}`,
    );
  }
  const { routes } = event.body;
  const extra = { ...routes[0], routeId: randomUUID() };
  validate("Snapshot", { ...event.body, routes: [...routes, extra] }, false);
}
