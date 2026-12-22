module keys {
  // Two verified grant slots compete for one reconnect of an existing member.
  // A remote activation can arrive after the tentative authority transaction.
  pure val attempts = Set(0, 1)
  pure val horizon = 5
  pure val oldKey = 0
  pure val newKey = 1
  pure val oldExpiry = 3
  pure val newExpiry = 4
  pure val empty = { kid: -1, generation: -1 }
  type Grant = { kid: int, generation: int }
  type State = {
    now: int, revokedAt: int -> int, generation: int, memberKid: int,
    grants: int -> Grant, candidate: int, applied: bool, committed: int,
    mediaUntil: int, waitingForReady: bool, violation: bool
  }
  var s: State

  action init = s' = {
    now: 0, revokedAt: Map(oldKey -> -1, newKey -> -1), generation: 0, memberKid: oldKey,
    grants: Map(0 -> empty, 1 -> empty), candidate: -1, applied: false, committed: -1,
    mediaUntil: 2, waitingForReady: false, violation: false,
  }

  pure def expiry(kid: int): int = if (kid == oldKey) oldExpiry else newExpiry
  pure def verificationKeyAvailable(kid: int, now: int): bool =
    (kid == oldKey and now < oldExpiry) or (kid == newKey and now >= 1)

  val canSend = s.now < s.mediaUntil
  pure def revoked(x: State, kid: int): bool = if (kid == -1) false else x.revokedAt.get(kid) >= 0
  pure def eligible(x: State, g: Grant): bool = all {
    g.kid != -1, not(revoked(x, g.kid)),
    g.generation == x.generation, x.now < expiry(g.kid),
  }

  action verifyProof(i: int, kid: int, correctKey: bool): bool = all {
    s.grants.get(i) == empty, verificationKeyAvailable(kid, s.now), s.now < expiry(kid),
    s' = if (correctKey)
      { ...s, grants: s.grants.set(i, { kid: kid, generation: s.generation }) }
    else s,
  }

  val authorized = not(revoked(s, s.memberKid)) and not(s.waitingForReady)
  def canReserve(i: int): bool = s.generation == 0 and s.candidate == -1
    and authorized and eligible(s, s.grants.get(i))
  action reserve(i: int): bool = all {
    canReserve(i),
    s' = { ...s, candidate: i, applied: false },
  }

  action applyIntent(i: int): bool = all {
    s.candidate == i, not(s.applied), authorized, eligible(s, s.grants.get(i)),
    s' = { ...s, applied: true },
  }

  // applied records a timely acceptance, even when its receipt arrives after expiry.
  def stillAuthorized(i: int): bool = authorized and not(revoked(s, s.grants.get(i).kid))
    and s.grants.get(i).generation == s.generation
  def canActivate(i: int): bool = s.candidate == i and s.applied and stillAuthorized(i)
  action activate(i: int): bool = {
    val grant = s.grants.get(i)
    // Keep the audit independent of the guard so a weakened guard is detectable.
    val unauthorized = revoked(s, grant.kid) or revoked(s, s.memberKid) or not(s.applied)
      or grant.generation != s.generation
    all {
      canActivate(i),
      s' = {
        ...s, candidate: -1, applied: false, committed: i, generation: s.generation + 1,
        memberKid: grant.kid, mediaUntil: s.now + 2,
        waitingForReady: false, violation: s.violation or unauthorized,
      },
    }
  }

  def canRetry(i: int): bool = s.candidate == i or s.committed == i
  action retry(i: int): bool = all {
    canRetry(i),
    s' = s,
  }

  action cancelInvalid(i: int): bool = all {
    s.candidate == i, not(stillAuthorized(i)) or (not(s.applied) and not(eligible(s, s.grants.get(i)))),
    s' = { ...s, candidate: -1, applied: false },
  }

  action revoke(kid: int): bool = all {
    not(revoked(s, kid)),
    s' = { ...s, revokedAt: s.revokedAt.set(kid, s.now) },
  }
  action observeRevocation = all {
    revoked(s, s.memberKid), canSend,
    s' = { ...s, mediaUntil: s.now },
  }
  val canRenew = authorized
  action renewMedia = all {
    canRenew,
    s' = { ...s, mediaUntil: s.now + 2 },
  }
  action reauthenticate(i: int): bool = all {
    revoked(s, s.memberKid), eligible(s, s.grants.get(i)), s.candidate == -1,
    s' = { ...s, memberKid: s.grants.get(i).kid, mediaUntil: s.now, waitingForReady: true },
  }
  val canReady = s.waitingForReady and not(revoked(s, s.memberKid)) and s.now < expiry(s.memberKid)
  action ready = all {
    canReady,
    s' = { ...s, waitingForReady: false },
  }
  action tick = all { s.now < horizon, s' = { ...s, now: s.now + 1 } }
  action waitAtHorizon = all { s.now == horizon, s' = s }

  action step = {
    nondet i = attempts.oneOf()
    nondet kid = Set(oldKey, newKey).oneOf()
    nondet correctKey = Set(false, true).oneOf()
    any {
      verifyProof(i, kid, correctKey), reserve(i), applyIntent(i), activate(i), retry(i),
      cancelInvalid(i), revoke(kid), observeRevocation, renewMedia, reauthenticate(i), ready,
      tick, waitAtHorizon,
    }
  }

  invariant activationAuthorized = not(s.violation)
  val noCandidateAfterRecovery = s.generation == 0 or s.candidate == -1
  invariant oneCandidate = (not(s.applied) or s.candidate != -1) and noCandidateAfterRecovery
  invariant finishedRecoveryHasNoCandidate = noCandidateAfterRecovery
  invariant revocationCutsPermits =
    not(revoked(s, s.memberKid)) or s.mediaUntil <= s.revokedAt.get(s.memberKid) + 2
  invariant delayedReadyBlocksSending = not(s.waitingForReady) or not(canSend)
}
