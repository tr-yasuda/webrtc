module recoveryWindowTests {
  import recoveryWindow.* from "./recoveryWindow"
  import deadlines.* from "./deadlines"
  action check(ok: bool): bool = all { assert(ok), w' = w }
  run earliestTest = init.then(lose(media)).then(advance(15000)).then(lose(signal))
    .then(restoreControl(signal)).then(advance(59999)).then(check(not(w.ended) and w.until == 60000))
    .then(advance(60000)).then(check(w.ended))
  run prepareAgainTest = init.then(lose(media)).then(prepare(61000))
    .then(advance(14899)).then(check(canApply)).then(advance(14900)).then(check(not(canApply)))
    .then(advance(15000)).then(prepare(18000)).then(check(w.candidate == 18000))
    .then(applyCandidate).then(check(w.until == 0 and w.missing == Set()))
  run revokeTest = init.then(lose(media)).then(prepare(61000)).then(lose(auth))
    .then(dropDemand).then(check(w.candidate == 0 and w.until == 60000))
    .then(restoreControl(auth)).then(check(w.until == 0))
  run submissionTest = init.then(check(all {
    issuedUntil(1000) == 2900, safeBefore(2799, 2900, true), not(safeBefore(2800, 2900, true)),
    not(stopProven(2999, 2900, true, true, false, false)),
    stopProven(3000, 2900, true, true, false, false),
    not(stopProven(3000, 2900, true, false, false, false)),
    not(stopProven(3000, 2900, false, true, false, false)),
    stopProven(0, 2900, false, false, true, false),
  }))
  run socketTest = init.then(check(all {
    not(expiredSocket(24999, pingMs, false, 20000)), expiredSocket(25000, pingMs, false, 20000),
    expiredSocket(20000, pingMs, true, heartbeatMs), graceEnd(1999) == 61000,
    renewMs * 4 == permitMs,
  }))
}
