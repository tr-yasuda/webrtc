module keyFetch {
  import deadlines.* from "./deadlines"
  type Cache = { fetched: int, revision: int, started: int, running: bool, waiters: int }
  type Response = { revision: int, sameKeys: bool, unique: bool, stableMaterial: bool,
    bytes: int, keys: int, trustedOrigin: bool }
  pure def usable(c: Cache, now: int): bool = c.fetched >= 0 and now < c.fetched + 60000
  pure def due(c: Cache, now: int): bool =
    not(c.running) and (c.started < 0 or now >= c.started + 15000)
  pure def resolve(c: Cache, now: int, known: bool, waited: int): str =
    if (usable(c, now) and known) "verifyLocally"
    else if (c.running and now >= c.started + 1000) "AUTH_UNAVAILABLE"
    else if (not(c.running) and c.started >= 0 and now < c.started + 1000)
      (if (usable(c, now) and c.fetched == c.started) "GRANT_INVALID" else "AUTH_UNAVAILABLE")
    else if (waited >= 500 or c.waiters >= 64) "AUTH_UNAVAILABLE"
    else if (c.running) "share" else "fetch"
  pure def accept(c: Cache, r: Response, now: int, started: int): bool = all {
    c.running, c.started == started, now < started + 1000, r.trustedOrigin,
    r.bytes <= 32768, r.keys <= 8, r.unique, r.stableMaterial,
    r.revision > c.revision or (r.revision == c.revision and r.sameKeys),
  }
  pure def canRotate(published: int, now: int, regions: Set[int], ready: Set[int]): bool =
    now >= published + 60000 and regions.subseteq(ready)
  pure def canRetire(stopped: int, now: int, lastExpiry: int): bool =
    now >= stopped + (grantSeconds + 1) * 1000 and now >= lastExpiry
}
