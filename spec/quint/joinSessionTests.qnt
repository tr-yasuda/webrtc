module joinSessionTests {
  import joinSession.* from "./joinSession"
  action check(ok: bool): bool = all {
    assert(ok and uniqueMember and liveOwner), ledger' = ledger, event' = "check",
  }
  run joinedTest = init.then(join).then(join).then(check(ledger.members == 1))
    .then(leave).then(check(ledger.ended))
  run responseLostTest = init.then(join).then(retry).then(oldClose)
    .then(check(ledger.owner == 2 and not(ledger.offline))).then(leave).then(check(ledger.ended))
  run canceledFirstTest = init.then(cancel).then(join).then(check(ledger.canceled and ledger.members == 0))
  run committedFirstTest = init.then(join).then(cancel).then(oldClose)
    .then(check(ledger.members == 1)).then(leave).then(check(ledger.ended))
  run leaveResponseLostTest = init.then(join).then(leave).then(join)
    .then(check(ledger.ended and ledger.members == 1 and ledger.owner == 0))
  run delayedJoinTest = init.then(join).then(retry).then(join)
    .then(check(ledger.owner == 2)).then(leave).then(check(ledger.ended))
  run staleLeaveTest = init.then(join).then(retry).then(oldLeave)
    .then(check(ledger.owner == 2 and not(ledger.ended))).then(leave)
  run recoveryExpiredTest = init.then(join).then(oldClose).then(expire).then(join)
    .then(check(ledger.ended and ledger.owner == 0))
  run exitLookupTest = init.then(join).then(oldClose).then(cancel)
    .then(check(ledger.offline and ledger.owner == 2)).then(expire).then(check(ledger.ended))
  run disconnectFirstTest = init.then(join).then(oldClose).then(check(ledger.offline))
    .then(retry).then(leave).then(check(ledger.ended))
}
