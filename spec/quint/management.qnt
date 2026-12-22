module management {
  import deadlines.* from "./deadlines"
  type Access = { validSecret: bool, revoked: bool, expiry: int, version: int,
    tenant: int, operations: Set[str], restricted: bool, rooms: Set[int] }
  type Request = { op: str, tenant: int, room: int, version: int, exists: bool }
  pure def authorize(key: Access, req: Request, now: int): int =
    if (not(key.validSecret) or key.revoked or key.expiry <= now or key.version != req.version) 401
    else if (req.tenant != key.tenant or (req.op != "create" and not(req.exists))) 404
    else if (not(key.operations.contains(req.op))) 403
    else if (key.restricted and not(key.rooms.contains(req.room))) 403
    else if (Set("create","grant").contains(req.op)) 201 else 200
  pure def memberReply(op: str, status: str): int =
    if (op == "delete" and status != "ended") 202 else 200
  pure def retained(endedAt: int, now: int): bool =
    endedAt < 0 or now < endedAt + retentionMs
}
