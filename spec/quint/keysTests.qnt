module keysTests {
  import keys.* from "./keys"

  action expectState(ok: bool): bool = all {
    assert(ok), s' = s,
  }

  action checkPending(i: int): bool = all {
    assert(s.candidate == i and s.generation == 0), s' = s,
  }
  action checkRestored(kid: int): bool = all {
    assert(s.generation == 1 and s.candidate == -1 and canSend and s.memberKid == kid), s' = s,
  }

  run overlapAndCompetitionTest = init.then(tick)
    .then(verifyProof(0, oldKey, true)).then(verifyProof(1, newKey, true))
    .then(reserve(0)).then(expectState(not(canReserve(1))))
    .then(retry(0)).then(checkPending(0)).then(applyIntent(0))
    .then(activate(0)).then(checkRestored(oldKey)).then(retry(0))
    .then(expectState(not(canRetry(1)))).then(expectState(not(canReserve(1))))

  run revokedAfterIntentTest = init.then(verifyProof(0, oldKey, true)).then(reserve(0))
    .then(applyIntent(0)).then(revoke(oldKey))
    .then(expectState(not(canActivate(0))))
    .then(cancelInvalid(0)).then(tick).then(verifyProof(1, newKey, true))
    .then(expectState(not(canReserve(1)))).then(reauthenticate(1)).then(ready)
    .then(reserve(1)).then(applyIntent(1)).then(activate(1)).then(checkRestored(newKey))

  run expiresBeforeActivationTest = init.then(verifyProof(0, oldKey, true)).then(reserve(0))
    .then(tick).then(tick).then(tick)
    .then(expectState(not(canActivate(0))))
    .then(cancelInvalid(0))

  run wrongProofKeyTest = init.then(verifyProof(0, oldKey, false))
    .then(expectState(not(canReserve(0))))

  run normalRetirementKeepsMediaTest = init.then(tick).then(tick).then(tick)
    .then(renewMedia)
    .then(expectState(not(verificationKeyAvailable(oldKey, s.now)) and canSend))

  run reauthPreservesMemberTest = init.then(revoke(oldKey))
    .then(expectState(canSend))
    .then(observeRevocation)
    .then(expectState(not(canSend)))
    .then(tick).then(verifyProof(0, newKey, true)).then(reauthenticate(0))
    .then(expectState(not(canRenew))).then(ready).then(renewMedia)
    .then(expectState(canSend and s.memberKid == newKey and s.generation == 0))

  run revocationNotificationLostTest = init.then(revoke(oldKey)).then(tick).then(tick)
    .then(expectState(not(canRenew)))
    .then(expectState(not(canSend)))

  run delayedReceiptTest = init.then(verifyProof(0, oldKey, true)).then(reserve(0))
    .then(applyIntent(0)).then(tick).then(tick).then(tick)
    .then(activate(0)).then(checkRestored(oldKey))

  run memberRevokedDuringRecoveryTest = init.then(tick).then(verifyProof(0, newKey, true))
    .then(reserve(0)).then(applyIntent(0)).then(revoke(oldKey))
    .then(expectState(not(canActivate(0)))).then(cancelInvalid(0))
    .then(reauthenticate(0)).then(ready).then(renewMedia)

  run expiredReadyTest = init.then(revoke(oldKey)).then(tick)
    .then(verifyProof(0, newKey, true)).then(reauthenticate(0))
    .then(tick).then(tick).then(tick)
    .then(expectState(not(canReady) and not(canRenew) and not(canSend)))
}
