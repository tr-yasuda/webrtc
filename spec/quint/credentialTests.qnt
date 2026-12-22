module credentialTests {
  import credential.* from "./credential"
  pure val identity = { tenant: 1, room: 1, subject: 2, thumbprint: 3 }
  pure val member = { identity: identity, id: 7, generation: 2, committedAttempt: 5,
    ended: false, ending: false, resumeUntil: -1 }
  pure val grant = { identity: identity, member: 7, generation: 2, attempt: -1, resume: true,
    iat: 1, nbf: 0, exp: 61, jti: 8, issuer: 2, audience: 3 }
  pure val challenge = { socket: 4, nonce: 9, createdMs: 1000, used: false }
  pure val proof = { socket: 4, nonce: 9, audience: 3, jti: 8, signingKey: 3, validSignature: true }
  run proofTest = assert(all {
    verify(challenge, grant, proof, 10999, true, 2, 3),
    not(verify(challenge, grant, proof, 11000, true, 2, 3)),
    not(verify(consume(challenge), grant, proof, 1001, true, 2, 3)),
    not(verify(challenge, grant, proof.with("socket", 5), 1001, true, 2, 3)),
    not(verify(challenge, grant, proof.with("jti", 0), 1001, true, 2, 3)),
    not(verify(challenge, grant, proof.with("signingKey", 1), 1001, true, 2, 3)),
    not(verify(challenge, grant, proof, 1001, false, 2, 3)),
  })
  run lookupScopeTest = assert(all {
    resumeScope(grant, member, 60999, false) == "owner",
    resumeScope(grant, member, 61000, false) == "GRANT_EXPIRED",
    resumeScope(grant, member, 2000, true) == "GRANT_REVOKED",
    resumeScope(grant, member.with("ended", true), 2000, false) == "MEMBER_ENDED",
    resumeScope(grant.with("generation", 1), member, 2000, false) == "STALE_GENERATION",
    resumeScope({ ...grant, generation: 1, attempt: 5 }, member, 2000, false) == "lookup",
    resumeScope(grant.with("identity", identity.with("tenant", 9)), member, 2000, false) == "FORBIDDEN",
  })
}
