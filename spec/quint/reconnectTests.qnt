module reconnectTests {
  import admission.* from "./admission"
  import reconnect.* from "./reconnect"
  action checkState(ok: bool): bool = all { assert(ok), s' = s }

  run scopeTest = init.then(checkState(all {
    admissible(1, original),
    not(admissible(1, original.with("verified", false))),
    not(admissible(1, original.with("tenant", 2))),
    not(admissible(1, original.with("room", 2))),
    not(admissible(1, original.with("member", 2))),
    not(admissible(1, original.with("canResume", false))),
    not(admissible(1, original.with("session", 1))),
    not(admissible(1, original.with("expires", 0)))
  }))
  run contenders = init.then(verify(1, original)).then(verify(2, original))
  run raceTest = contenders.then(reserve(1))
    .then(checkState(not(reservable(2)) and currentId(0))).then(activate(1))
    .then(checkState(not(currentId(0)) and currentId(1))).then(sweep)
    .then(checkState(s.allocated == Set(1) and not(reservable(2))))
  run lostAckTest = contenders.then(reserve(1)).then(activate(1))
    .then(checkState(currentId(1) and not(reservable(1)) and not(committable(1))))
  run expiredTest = contenders.then(tick).then(tick).then(reserve(1)).then(tick)
    .then(checkState(not(committable(1)) and currentId(0) and not(reservable(2))))
    .then(sweep).then(checkState(s.allocated == Set(0)))
  run timedOutTest = contenders.then(reserve(1)).then(tick).then(tick)
    .then(sweep).then(reserve(2)).then(activate(2)).then(sweep)
    .then(checkState(s.allocated == Set(2) and not(committable(1))))
  run revokedTest = contenders.then(reserve(1)).then(revoke).then(sweep)
    .then(checkState(not(committable(1)) and not(reservable(2)) and s.allocated == Set()))
  run graceTest = contenders.then(close(0)).then(tick).then(reserve(2)).then(activate(2))
    .then(tick).then(sweep).then(checkState(s.joined and currentId(2) and s.allocated == Set(2)))
  run muteDuringReconnectTest = contenders.then(close(0)).then(reserve(1)).then(mute)
    .then(activate(1)).then(sweep)
    .then(checkState(s.joined and currentId(1) and s.muted and not(s.sending)))
  run lateReservationTest = contenders.then(exitOffline).then(reserve(2))
    .then(checkState(not(committable(2)) and not(s.sending)))
    .then(tick).then(tick).then(sweep).then(checkState(s.allocated == Set()))
  run offlineExitTest = contenders.then(reserve(1)).then(exitOffline)
    .then(checkState(not(s.sending) and not(committable(1))))
    .then(tick).then(tick).then(sweep)
    .then(checkState(not(s.joined) and s.allocated == Set()))
  run crashedTest = contenders.then(reserve(1)).then(silentLoss).then(tick).then(tick)
    .then(sweep).then(checkState(not(s.joined) and s.allocated == Set()))
}
