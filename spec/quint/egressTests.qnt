module egressTests {
  import egress.* from "./egress"

  action checkState(ok: bool): bool = all { assert(ok), s' = s }

  run queuedPacketBeforeSuccessTest = init.then(queue(false)).then(beginStop)
    .then(send(false)).then(checkState(not(s.success) and not(s.old.queued)))
    .then(stopRoute(false)).then(receiveStopAck(false)).then(finishStop)
    .then(checkState(s.success and not(s.sentAfterSuccess)))

  run queuedPacketsStopTest = init.then(queue(false)).then(issue(true, 2))
    .then(receiveGrant(true, 2)).then(queue(true)).then(beginStop)
    .then(stopRoute(false)).then(receiveStopAck(false))
    .then(checkState(not(stopConfirmed) and maySend(true)))
    .then(stopRoute(true)).then(receiveStopAck(true)).then(finishStop)
    .then(checkState(all {
      s.success, s.old.queued, s.candidate.queued, not(maySend(false)), not(maySend(true))
    }))

  run delayedGrantAtExpiryTest = init.then(issue(false, 3)).then(beginStop)
    .then(crash).then(tick).then(tick).then(restart)
    .then(checkState(not(stopConfirmed) and not(canIssue(true, 3))))
    .then(tick).then(finishStop).then(receiveGrant(false, 3))
    .then(checkState(s.success and not(maySend(false))))

  run mixedAckAndExpiryTest = init.then(issue(false, 3)).then(issue(true, 2))
    .then(receiveGrant(true, 2)).then(queue(true)).then(beginStop).then(stopRoute(false))
    .then(crash).then(tick).then(restart).then(receiveStopAck(false))
    .then(checkState(not(stopConfirmed))).then(crash).then(tick).then(restart).then(finishStop)
    .then(checkState(all {
      s.success, s.now < s.old.issuedUntil, s.candidate.queued, not(maySend(true))
    }))

  run delayedGrantAfterAckTest = init.then(issue(false, 3)).then(beginStop)
    .then(stopRoute(false)).then(receiveStopAck(false)).then(finishStop)
    .then(receiveGrant(false, 3))
    .then(checkState(s.success and s.now < s.old.installedUntil and not(maySend(false))))
}
