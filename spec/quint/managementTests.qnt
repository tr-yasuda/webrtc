module managementTests {
  import management.* from "./management"
  pure val key = { validSecret: true, revoked: false, expiry: 20, version: 1, tenant: 5,
    operations: Set("read", "delete"), restricted: true, rooms: Set(2) }
  pure val req = { op: "delete", tenant: 5, room: 2, version: 1, exists: true }
  run forceLeaveTest = assert(all {
    authorize(key, req, 19) == 200, authorize(key, req, 20) == 401,
    authorize(key.with("revoked", true), req, 1) == 401,
    authorize(key.with("version", 2), req, 1) == 401,
    authorize(key, req.with("tenant", 4), 1) == 404,
    authorize(key, req.with("op", "grant"), 1) == 403,
    authorize(key, req.with("room", 3), 1) == 403,
    memberReply("delete", "ending") == 202, memberReply("read", "ending") == 200,
    memberReply("delete", "ended") == 200, retained(-1, 86400001), retained(1, 86400000),
  })
  pure val full = { members: 128, publications: 512, own: 4, subscriptions: 64 }
  run saturationTest = assert(all {
    Set("join", "publish", "subscribe").forall(op => admit(op, full, false, true, true) == "RESOURCE_LIMIT"),
    admit("subscribe", full, true, true, false) == "replay",
    admit("subscribe", full, true, false, true) == "IDEMPOTENCY_CONFLICT",
    admit("stop", full, false, true, false) == "reserved",
    admit("publish", full.with("own", 3), false, true, true) == "RESOURCE_LIMIT",
    admit("publish", full.with("publications", 511), false, true, true) == "RESOURCE_LIMIT",
    admit("subscribe", full.with("subscriptions", 63), false, true, true) == "commit",
    addBinding(1048576, 256, false, false) == "apply",
    addBinding(1048577, 256, true, true) == "cancelCandidate",
    addBinding(100, 257, false, true) == "migrate",
    addBinding(100, 257, false, false) == "RESOURCE_LIMIT",
  })
}
