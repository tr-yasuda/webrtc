module keyCacheTests {
  import keyCache.* from "./keyCache"

  action expectState(ok: bool): bool = all {
    assert(ok), cache' = cache,
  }

  run unknownKidsShareFetchTest = init.then(start).then(sharedWait(2)).then(sharedWait(3))
    .then(expectState(not(canStart))).then(expectState(not(canWait(newKey))))
    .then(verifyWithCache(oldKey))
    .then(expectState(cache.starts == 1 and cache.flight.waiters == 2))
    .then(failFetch)
    .then(expectState(not(canStart)))

  run failedRefreshDoesNotExtendCacheTest = init.then(tick).then(start).then(failFetch)
    .then(tick).then(verifyWithCache(oldKey)).then(start).then(tick).then(failFetch)
    .then(expectState(not(hasKey(oldKey))))

  run staleFlightCannotResetAgeTest = init.then(start).then(tick).then(complete)
    .then(tick).then(tick)
    .then(expectState(cache.snapshotStarted == 0 and not(hasKey(oldKey))))

  run prepublicationAndOverlapTest = init.then(publish).then(tick).then(start).then(complete)
    .then(tick).then(tick).then(switchSigner)
    .then(verifyWithCache(oldKey)).then(verifyWithCache(newKey))
    .then(tick).then(tick).then(retire).then(start).then(complete)
    .then(expectState(hasKey(newKey) and not(hasKey(oldKey))))
}
