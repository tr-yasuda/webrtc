module retryTests {
  import retry.* from "./retry"
  pure val normal = { retryAfter: -1, ended: false, leaving: false, newAttempt: false }
  run responseLossTest = assert(all {
    joinQuery(100, 10100) == "wait", joinQuery(100, 10101) == "lookupSameKey",
    joinQuery(100, 120099) == "lookupSameKey", joinQuery(100, 120100) == "askToJoin",
    delay(initialMs, 0, -1) == 125, delay(initialMs, 125, -1) == 250,
    delay(10000, 0, 20000) == 20000, nextInterval(8000, false) == 10000,
    nextInterval(10000, true) == 250, nextInterval(250, false) == 500,
    canWake(99, 99, 100, false), not(canWake(100, 99, 100, false)),
    not(canWake(99, 99, 100, true)),
  })
  run lateRecoveryErrorAfterLeaveTest = {
    val leaving = normal.with("leaving", true)
    assert(all {
      Set("AUTH_UNAVAILABLE", "GRANT_EXPIRED", "GRANT_REVOKED", "STALE_GENERATION",
        "CONNECTION_EXPIRED", "CAPACITY_EXHAUSTED").forall(code =>
          decide(code, leaving) == "lookupOnly" and
          decide(code, leaving.with("newAttempt", true)) == "lookupOnly"),
      decide("MEMBER_ENDED", leaving) == "confirm",
      decide("AUTH_UNAVAILABLE", leaving.with("ended", true)) == "confirm",
    })
  }
  run errorTest = assert(all {
    decide("GRANT_EXPIRED", normal.with("newAttempt", true)) == "refreshAndRestart",
    decide("GRANT_REVOKED", normal) == "refresh",
    decide("GRANT_REVOKED", normal.with("retryAfter", 500)) == "lookupOnly",
    decide("GRANT_REVOKED", { ...normal, newAttempt: true, retryAfter: 0 }) == "lookupOnly",
    decide("GRANT_REVOKED", { ...normal, ended: true, retryAfter: 500 }) == "end",
    decide("GRANT_REVOKED", { ...normal, leaving: true, retryAfter: 1 }) == "lookupOnly",
    decide("GRANT_REVOKED", normal.with("ended", true)) == "end",
    Set("GRANT_INVALID", "PROOF_INVALID", "UNAUTHENTICATED").forall(c => decide(c, normal) == "closeAndReport"),
    Set("AUTH_UNAVAILABLE", "INTERNAL_UNAVAILABLE", "CAPACITY_EXHAUSTED").forall(c =>
      decide(c, normal) == "retrySame" and decide(c, normal.with("newAttempt", true)) == "retryNew"),
    decide("CANDIDATE_CONFLICT", normal) == "syncCandidate",
    Set("STALE_GENERATION", "STALE_ROUTE").forall(c => decide(c, normal) == "syncIntent"),
    Set("CONNECTION_EXPIRED", "INVALID_NEGOTIATION", "INVALID_ICE_CANDIDATE").forall(c =>
      decide(c, normal) == "stopNegotiationAndSync"),
    decide("UNSUPPORTED_MEDIA", normal) == "failTrack",
    Set("FORBIDDEN", "NOT_FOUND", "SELF_SUBSCRIBE", "BAD_REQUEST", "IDEMPOTENCY_CONFLICT",
      "RESOURCE_LIMIT").forall(c => decide(c, normal) == "requireInput"),
    decide("RESOURCE_LIMIT", normal.with("retryAfter", 1)) == "retrySame",
  })
}
