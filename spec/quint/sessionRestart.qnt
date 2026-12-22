module sessionRestart {
  import deadlines.* from "./deadlines"

  // 一つの台帳を使う三つの起動を 1 から 3、所有者がいない状態を 0 とする。
  var owner: int
  var lastOwner: int
  var until: int
  var firstDeadline: int
  var lastHeartbeat: int
  var now: int
  var ended: bool

  pure def restartDeadline(saved: int, heartbeat: int, observed: int): int =
    if (saved > 0) saved else graceEnd(earlier(heartbeat + ownerTimeoutMs, observed))

  action init = all {
    owner' = 1, lastOwner' = 1, until' = 0, now' = 0, ended' = false,
    firstDeadline' = 0, lastHeartbeat' = 0,
  }

  action disconnect = all {
    owner > 0, until == 0, until' = graceEnd(now), firstDeadline' = graceEnd(now),
    owner' = owner, lastOwner' = lastOwner, lastHeartbeat' = lastHeartbeat,
    now' = now, ended' = ended,
  }

  action loseOwner = all {
    owner > 0, owner' = 0, lastOwner' = lastOwner,
    until' = until, now' = now, ended' = ended,
    firstDeadline' = firstDeadline, lastHeartbeat' = lastHeartbeat,
  }

  action start = all {
    owner == 0, lastOwner < 3, now >= lastHeartbeat + ownerTimeoutMs,
    owner' = lastOwner + 1, lastOwner' = lastOwner + 1,
    until' = restartDeadline(until, lastHeartbeat, now),
    firstDeadline' = if (firstDeadline > 0) firstDeadline else graceEnd(lastHeartbeat + ownerTimeoutMs),
    ended' = (ended or now >= restartDeadline(until, lastHeartbeat, now)),
    lastHeartbeat' = now, now' = now,
  }

  action tick = all {
    now < 90000, now' = now + heartbeatMs, owner' = owner, lastOwner' = lastOwner,
    lastHeartbeat' = if (owner > 0) now + heartbeatMs else lastHeartbeat,
    until' = until, firstDeadline' = firstDeadline,
    ended' = (ended or (owner > 0 and until > 0 and now + heartbeatMs >= until)),
  }

  action step = any { disconnect, loseOwner, start, tick, all {
    owner' = owner, lastOwner' = lastOwner, until' = until, now' = now, ended' = ended,
    firstDeadline' = firstDeadline, lastHeartbeat' = lastHeartbeat,
  }}
  invariant currentOwner = owner == 0 or owner == lastOwner
  invariant savedDeadline = until == firstDeadline
  invariant noExpiredAdmission = owner == 0 or until == 0 or now < until or ended
}
