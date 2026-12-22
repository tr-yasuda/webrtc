module memberLifecycleTests {
  import state.* from "./state"
  import resources.* from "./resources"
  import pubsub.* from "./pubsub"
  import placement.* from "./placement"
  import migration.* from "./migration"
  import management.* from "./management"
  import credential.* from "./credential"
  import deadlines.* from "./deadlines"
  import ownership as lease from "./ownership"

  // lease は SFU 1 に移す購読者 1 の候補枠だけを追跡する。
  pure val key = { validSecret: true, revoked: false, expiry: 90000, version: 1, tenant: 5,
    operations: Set("create", "grant", "delete"), restricted: false, rooms: Set(2) }
  pure val room = { op: "create", tenant: key.tenant, room: 2, version: 1, exists: false }
  pure def identity(i: int): Identity =
    { tenant: room.tenant, room: room.room, subject: i, thumbprint: 10 + i }
  pure def grant(i: int): GrantClaims = {
    identity: identity(i), member: -1, generation: -1, attempt: -1, resume: false,
    iat: 1, nbf: 0, exp: 61, jti: 20 + i, issuer: 2, audience: 3,
  }
  pure def authenticated(g: GrantClaims, i: int, now: int): bool = {
    val socket = if (g.resume) 10 + i else i
    val challenge = { socket: socket, nonce: 30 + socket, createdMs: now, used: false }
    val proof = { socket: socket, nonce: 30 + socket, audience: 3, jti: g.jti,
      signingKey: identity(i).thumbprint, validSignature: true }
    g.identity == identity(i) and verify(challenge, g, proof, now, true, 2, 3)
  }
  action stay = lease::slot' = lease::slot
  action unchanged = all { p' = p, m' = m, h' = h }
  action check(condition: bool): bool = all { assert(condition), unchanged, stay }
  action enter(i: int): bool = all {
    authorize(key, { ...room, op: "grant", exists: p.room }, 1000) == 201,
    authenticated(grant(i), i, 1000), join(i), stay,
  }
  run streaming = all { init, lease::init }
    .then(all { authorize(key, room, 0) == 201, createRoom, stay })
    .then(enter(sender)).then(enter(1)).then(enter(2))
    .then(check(nodes.forall(n => load(n) == 0)))
    .then(all { publish, stay }).then(all { attach(sender, 1), stay })
    .then(all { subscribe(1), stay }).then(all { attach(1, 2), stay })
    .then(all { subscribe(2), stay }).then(all { attach(2, 2), stay })
    .then(check(active == viewers))

  pure val resumeGrant = { ...grant(1), member: 1, generation: 1, resume: true, jti: 41 }
  // この操作列で解放を待つのは購読者 1 の現行経路と候補だけ。
  val ending = not(p.joined.contains(1)) and nodes.exists(n => awaitingRelease(n) > 0)
  val viewer = { identity: identity(1), id: 1, generation: 1, committedAttempt: -1,
    ended: not(p.joined.contains(1)) and not(ending), ending: ending, resumeUntil: graceEnd(2000) }
  pure val start = 3000
  def maySwitch(now: int): bool = all {
    ready(1), lease::slot.holder == 1, resumeScope(resumeGrant, viewer, now, false) == "owner",
    safeBefore(now, prepareEnd(start, resumeGrant.exp * 1000, viewer.resumeUntil), true),
  }
  run migrating = streaming.then(all { drain(2), stay })
    .then(all {
      authenticated(resumeGrant, 1, start), resumeScope(resumeGrant, viewer, start, false) == "owner",
      prepare(1, 1), lease::acquire(1),
    })
    .then(all { prepare(2, 1), stay })
    .then(all { connect(1), stay }).then(check(not(maySwitch(4000))))
    .then(all { receive(1, 1), stay })

  run switchBeforeDeadlineTest = migrating
    .then(check(maySwitch(17899) and not(maySwitch(17900))))
    .then(all { maySwitch(17899), cutover(1), stay })
    .then(check(active == viewers and load(2) == 2))
    .then(all { reclaim(1), stay })
    .then(check(active == viewers and load(2) == 1 and lease::slot.holder == 1))

  run forceLeaveDuringMigrationTest = migrating
    .then(all {
      authorize(key, { ...room, op: "delete", exists: p.joined.contains(1) }, 5000) == 200,
      leave(1), lease::requestRelease,
    })
    .then(check(resumeScope(resumeGrant, viewer, 5001, false) == "GRANT_REVOKED"))
    .then(check(not(maySwitch(5001)) and active == Set(2) and load(1) == 3 and load(2) == 2))
    .then(all { unchanged, lease::crash }).then(all { unchanged, lease::takeOver })
    .then(all { unchanged, lease::confirmRelease }).then(all { unchanged, lease::deliverRelease })
    .then(check(not(lease::matches) and lease::slot.holder == 1 and load(1) == 3))
    .then(all { releaseConfirmed(1), lease::sweep })
    .then(check(ending and load(2) == 2))
    .then(all { releaseConfirmed(2), stay })
    .then(check(resumeScope(resumeGrant, viewer, 6000, false) == "MEMBER_ENDED"))
    .then(check(load(1) == 2 and load(2) == 1 and lease::slot.holder == lease::free))
    .then(all { connect(2), stay }).then(all { receive(2, 2), stay })
    .then(all { cutover(2), stay }).then(all { reclaim(2), stay })
    .then(all { stop(2), stay })
    .then(check(active == Set(2) and load(1) == 2 and load(2) == 0))
}
