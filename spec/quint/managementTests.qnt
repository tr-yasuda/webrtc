module managementTests {
  import management.* from "./management"
  pure val key = { validSecret: true, revoked: false, expiry: 20, version: 1, tenant: 5,
    operations: Set("read", "delete"), restricted: true, rooms: Set(2) }
  pure val req = { op: "delete", tenant: 5, room: 2, version: 1, exists: true }
  run forceLeaveTest = assert(all {
    authorize(key, req, 19) == 200, authorize(key, req, 20) == 401,
    authorize(key.with("revoked", true), req, 1) == 401,
    authorize(key.with("version", 2), req, 1) == 401,
    authorize(key, req.with("room", 3), 1) == 403,
    memberReply("delete", "ending") == 202, memberReply("read", "ending") == 200,
    memberReply("delete", "ended") == 200, retained(-1, 86400001), retained(1, 86400000),
  })
  run tenantBoundaryTest = {
    val grant = req.with("op", "grant")
    val foreignGrant = grant.with("tenant", 4)
    assert(all {
      authorize(key, foreignGrant, 20) == 401,
      authorize(key, foreignGrant, 1) == 404,
      authorize(key, req.with("tenant", 4), 1) == 404,
      authorize(key, grant.with("exists", false), 1) == 404,
      authorize(key, grant, 1) == 403,
      authorize(key.with("operations", Set("grant")), grant, 1) == 201,
    })
  }
}
