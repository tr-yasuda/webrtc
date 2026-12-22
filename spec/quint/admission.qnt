module admission {
  // Signature, algorithm, issuer, audience and proof of possession are checked
  // by the verifier. The model receives their result, never credentials.
  type Grant = {
    verified: bool, tenant: int, room: int, member: int,
    session: int, canResume: bool, expires: int
  }
  pure def allowed(g: Grant, now: int, epoch: int): bool = all {
    g.verified, g.canResume, g.tenant == 1, g.room == 1, g.member == 1,
    g.session == epoch, now < g.expires
  }
  pure val original = {
    verified: true, tenant: 1, room: 1, member: 1, session: 0, canResume: true, expires: 3
  }
}
