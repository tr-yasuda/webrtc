module credential {
  import deadlines.* from "./deadlines"
  type Identity = { tenant: int, room: int, subject: int, thumbprint: int }
  type GrantClaims = {
    identity: Identity, member: int, generation: int, attempt: int, resume: bool,
    iat: int, nbf: int, exp: int, jti: int, issuer: int, audience: int,
  }
  type Presentation = {
    socket: int, nonce: int, audience: int, jti: int, signingKey: int, validSignature: bool
  }
  type Challenge = { socket: int, nonce: int, createdMs: int, used: bool }
  pure def consume(c: Challenge): Challenge = c.with("used", true)
  pure def verify(c: Challenge, g: GrantClaims, proof: Presentation, nowMs: int,
      grantSigned: bool, expectedIssuer: int, expectedAudience: int): bool = all {
    not(c.used), c.socket == proof.socket, c.nonce == proof.nonce,
    c.createdMs <= nowMs, nowMs < c.createdMs + challengeMs,
    grantSigned, proof.validSignature, proof.jti == g.jti,
    proof.signingKey == g.identity.thumbprint, proof.audience == expectedAudience,
    g.audience == expectedAudience, g.issuer == expectedIssuer,
    g.nbf == g.iat - 1, g.exp == g.iat + grantSeconds,
    g.nbf <= nowMs / 1000, g.iat <= nowMs / 1000 + 1, nowMs / 1000 < g.exp,
  }
  type Member = {
    identity: Identity, id: int, generation: int, committedAttempt: int,
    ended: bool, ending: bool, resumeUntil: int,
  }
  // -1 denotes an absent optional field.
  pure def resumeScope(g: GrantClaims, m: Member, now: int, revoked: bool): str =
    if (not(g.resume) or g.member != m.id or g.identity != m.identity) "FORBIDDEN"
    else if (m.ended) "MEMBER_ENDED"
    else if (revoked or m.ending or (m.resumeUntil >= 0 and now >= m.resumeUntil)) "GRANT_REVOKED"
    else if (now >= g.exp * 1000) "GRANT_EXPIRED"
    else if (g.generation == m.generation and g.attempt == -1) "owner"
    else if (g.generation + 1 == m.generation and g.attempt >= 0
      and g.attempt == m.committedAttempt) "lookup"
    else "STALE_GENERATION"
}
