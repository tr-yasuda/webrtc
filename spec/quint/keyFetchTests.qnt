module keyFetchTests {
  import keyFetch.* from "./keyFetch"
  pure val cache = { fetched: 0, started: 15000, running: true, revision: 5, waiters: 63 }
  pure val response = { revision: 5, sameKeys: true, unique: true, stableMaterial: true,
    bytes: 32768, keys: 8, trustedOrigin: true }
  run localTest = assert(all {
    resolve(cache.with("waiters", 64), 15000, true, 0) == "verifyLocally",
    resolve(cache.with("waiters", 64), 15000, false, 0) == "AUTH_UNAVAILABLE",
    resolve(cache, 15499, false, 499) == "share",
    resolve(cache, 15500, false, 500) == "AUTH_UNAVAILABLE",
    resolve({ ...cache, running: false, fetched: 15000 }, 15999, false, 0) == "GRANT_INVALID",
    resolve(cache.with("running", false), 60000, true, 0) == "fetch",
    usable(cache, 59999), not(usable(cache, 60000)), due(cache.with("running", false), 30000),
  })
  run snapshotTest = assert(all {
    accept(cache, response, 15999, 15000), not(accept(cache, response, 16000, 15000)),
    not(accept(cache, response, 15999, 14000)),
    not(accept(cache, response.with("sameKeys", false), 15999, 15000)),
    not(accept(cache, response.with("keys", 9), 15999, 15000)),
    not(accept(cache, response.with("revision", 4), 15999, 15000)),
    not(accept(cache, response.with("bytes", 32769), 15999, 15000)),
  })
  run overlapTest = assert(all {
    not(canRotate(0, 59999, Set(1), Set(1))), not(canRotate(0, 60000, Set(1,2), Set(1))),
    canRotate(0, 60000, Set(1,2), Set(1,2)),
    not(canRetire(0, 60999, 60000)), not(canRetire(0, 61000, 62000)), canRetire(0, 61000, 61000),
  })
}
