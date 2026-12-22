module deadlines {
  // Monotone milliseconds for relative time, UTC milliseconds for cross-host checks.
  pure val prepareMs = 15000
  pure val recoveryMs = 60000
  pure val joinLookupMs = 120000
  pure val retentionMs = 86400000
  pure val pingMs = 15000
  pure val pongWaitMs = 10000
  pure val heartbeatMs = 5000
  pure val ownerTimeoutMs = 15000
  pure val permitMs = 2000
  pure val renewMs = 500
  pure val skewMs = 100
  pure val challengeMs = 10000
  pure val grantSeconds = 60

  pure def earlier(a: int, b: int): int = if (a < b) a else b
  pure def floorSecond(ms: int): int = (ms / 1000) * 1000
  pure def graceEnd(firstLoss: int): int = floorSecond(firstLoss + recoveryMs)
  pure def prepareEnd(start: int, grantExp: int, resumeUntil: int): int =
    floorSecond(earlier(start + prepareMs, earlier(grantExp, resumeUntil)))
  pure def expiredSocket(now: int, ping: int, pong: bool, heartbeat: int): bool =
    (not(pong) and now >= ping + pongWaitMs) or now >= heartbeat + ownerTimeoutMs
  pure def safeBefore(now: int, until: int, trusted: bool): bool =
    trusted and now + skewMs < until
  pure def issuedUntil(now: int): int = now - skewMs + permitMs
  pure def stopProven(now: int, until: int, trusted: bool, atomicExpiry: bool,
      drainedAck: bool, isolated: bool): bool =
    drainedAck or isolated or (atomicExpiry and trusted and now - skewMs >= until)
}
