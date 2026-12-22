module keyCache {
  // One cache and one issuer; response content is fixed at flight start.
  // Time units preserve the order of cooldown, cache expiry and prepublication.
  pure val oldKey = 0
  pure val newKey = 1
  pure val lookups = Set(oldKey, newKey, 2, 3)
  pure val maxAge = 3
  pure val horizon = 7
  pure val idle = { started: -1, version: -1, waiters: 0 }
  type Flight = { started: int, version: int, waiters: int }
  type Cache = {
    now: int, publishedAt: int, switchedAt: int, issuerVersion: int,
    snapshotVersion: int, snapshotStarted: int, flight: Flight, nextFetch: int, starts: int,
    acceptedWithExpiredCache: bool
  }
  var cache: Cache

  action init = cache' = {
    now: 0, publishedAt: -1, switchedAt: -1, issuerVersion: 0,
    snapshotVersion: 0, snapshotStarted: 0, flight: idle, nextFetch: 0, starts: 0,
    acceptedWithExpiredCache: false,
  }

  pure def kids(version: int): Set[int] =
    if (version == 0) Set(oldKey)
    else if (version == 1) Set(oldKey, newKey)
    else Set(newKey)
  val age = cache.now - cache.snapshotStarted
  val fresh = age < maxAge
  def hasKey(kid: int): bool = fresh and kids(cache.snapshotVersion).contains(kid)

  action publish = all {
    cache.issuerVersion == 0,
    cache' = { ...cache, publishedAt: cache.now, issuerVersion: 1 },
  }
  action switchSigner = all {
    cache.switchedAt == -1, cache.publishedAt >= 0,
    cache.now - cache.publishedAt >= maxAge, hasKey(newKey),
    cache' = { ...cache, switchedAt: cache.now },
  }
  action retire = all {
    cache.issuerVersion == 1, cache.switchedAt >= 0,
    cache.now - cache.switchedAt >= 2,
    cache' = { ...cache, issuerVersion: 2 },
  }
  val canStart = cache.flight == idle and cache.now >= cache.nextFetch
  action start = all {
    canStart,
    cache' = {
      ...cache, flight: { started: cache.now, version: cache.issuerVersion, waiters: 0 },
      nextFetch: cache.now + 1, starts: cache.starts + 1,
    },
  }
  def canWait(kid: int): bool = not(hasKey(kid)) and cache.flight != idle and cache.flight.waiters < 2
  action sharedWait(kid: int): bool = all {
    canWait(kid),
    cache' = { ...cache, flight: { ...cache.flight, waiters: cache.flight.waiters + 1 } },
  }
  action complete = all {
    cache.flight != idle, cache.now - cache.flight.started <= 1,
    cache.flight.version >= cache.snapshotVersion,
    cache' = { ...cache, snapshotVersion: cache.flight.version,
      snapshotStarted: cache.flight.started, flight: idle },
  }
  action failFetch = all { cache.flight != idle, cache' = { ...cache, flight: idle } }
  action verifyWithCache(kid: int): bool = all {
    hasKey(kid),
    cache' = { ...cache, acceptedWithExpiredCache: cache.acceptedWithExpiredCache or age >= maxAge },
  }
  action tick = all { cache.now < horizon, cache' = { ...cache, now: cache.now + 1 } }
  action waitAtHorizon = all { cache.now == horizon, cache' = cache }

  action step = {
    nondet kid = lookups.oneOf()
    any {
      publish, switchSigner, retire, start, sharedWait(kid), complete, failFetch, verifyWithCache(kid),
      tick, waitAtHorizon,
    }
  }

  invariant boundedRefresh = cache.starts <= cache.now + 1 and cache.flight.waiters <= 2
  invariant noStaleUse = not(cache.acceptedWithExpiredCache)
  invariant publicationBeforeSwitch =
    cache.switchedAt == -1 or cache.switchedAt - cache.publishedAt >= maxAge
}
