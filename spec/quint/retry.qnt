module retry {
  import deadlines.* from "./deadlines"
  pure val initialMs = 250
  pure def nextInterval(ms: int, stable: bool): int =
    if (stable) initialMs else earlier(ms * 2, 10000)
  // draw は 0 から間隔の半分を切り捨てた値までの一様乱数。待機時間の指定がない場合は minimum を -1 とする。
  pure def delay(ms: int, draw: int, minimum: int): int = {
    val jittered = ms - ms / 2 + draw
    if (jittered < minimum) minimum else jittered
  }
  pure def canWake(now: int, due: int, until: int, canceled: bool): bool =
    not(canceled) and due <= now and now < until
  pure def joinQuery(sent: int, now: int): str =
    if (now >= sent + joinLookupMs) "askToJoin"
    else if (now > sent + 10000) "lookupSameKey" else "wait"
  type Context = { retryAfter: int, ended: bool, leaving: bool, newAttempt: bool }
  pure def decide(code: str, c: Context): str =
    if (code == "MEMBER_ENDED" or c.ended) (if (c.leaving) "confirm" else "end")
    else if (c.leaving) "lookupOnly"
    else if (code == "GRANT_REVOKED" and c.retryAfter >= 0) "lookupOnly"
    else if (Set("GRANT_EXPIRED", "GRANT_REVOKED").contains(code))
      (if (c.newAttempt) "refreshAndRestart" else "refresh")
    else if (Set("PROOF_INVALID", "GRANT_INVALID", "UNAUTHENTICATED").contains(code)) "closeAndReport"
    else if (Set("AUTH_UNAVAILABLE", "INTERNAL_UNAVAILABLE", "CAPACITY_EXHAUSTED").contains(code)
      or (code == "RESOURCE_LIMIT" and c.retryAfter >= 0))
      (if (c.newAttempt) "retryNew" else "retrySame")
    else if (code == "CANDIDATE_CONFLICT") "syncCandidate"
    else if (Set("STALE_GENERATION", "STALE_ROUTE").contains(code)) "syncIntent"
    else if (Set("CONNECTION_EXPIRED", "INVALID_NEGOTIATION", "INVALID_ICE_CANDIDATE").contains(code))
      "stopNegotiationAndSync"
    else if (code == "UNSUPPORTED_MEDIA") "failTrack"
    else "requireInput"
}
