module egress {
  type Route = {
    issuedUntil: int, installedUntil: int,
    stopped: bool, stopObserved: bool, queued: bool
  }
  type Forwarding = {
    now: int, online: bool, closing: bool, success: bool,
    old: Route, candidate: Route, sentAfterSuccess: bool
  }
  var s: Forwarding

  pure def route(until: int): Route = {
    issuedUntil: until, installedUntil: until,
    stopped: false, stopObserved: false, queued: false
  }
  action init = s' = {
    now: 0, online: true, closing: false, success: false,
    old: route(1), candidate: route(0), sentAfterSuccess: false
  }

  def selected(candidate: bool): Route = if (candidate) s.candidate else s.old
  def withRoute(candidate: bool, value: Route): Forwarding =
    if (candidate) s.with("candidate", value) else s.with("old", value)

  def canIssue(candidate: bool, until: int): bool = all {
    s.online, not(s.closing), s.now < until, selected(candidate).issuedUntil < until,
    until <= 3
  }
  action issue(candidate: bool, until: int): bool = all {
    canIssue(candidate, until),
    s' = withRoute(candidate, selected(candidate).with("issuedUntil", until))
  }
  // 発行を止めた後にも許可が届く。到着時点から期限を計算し直すと、停止後まで送出できてしまう。
  action receiveGrant(candidate: bool, until: int): bool = {
    val r = selected(candidate)
    all {
      r.installedUntil < until, until <= r.issuedUntil,
      s' = withRoute(candidate, r.with("installedUntil", until))
    }
  }
  // 停止開始時に、現経路と候補の許可期限を同じ取引で確定する。
  action beginStop = all {
    s.online, not(s.closing), s' = s.with("closing", true)
  }
  action stopRoute(candidate: bool): bool = all {
    s.closing, not(selected(candidate).stopped),
    s' = withRoute(candidate, selected(candidate).with("stopped", true))
  }
  action receiveStopAck(candidate: bool): bool = all {
    s.online, selected(candidate).stopped, not(selected(candidate).stopObserved),
    s' = withRoute(candidate, selected(candidate).with("stopObserved", true))
  }
  // 共通の時刻は、送出時には SFU の時計の上限、失効判定時には管理側の時計の下限を表す。
  pure def confirmed(r: Route, now: int): bool = r.stopObserved or r.issuedUntil <= now
  val stopConfirmed = confirmed(s.old, s.now) and confirmed(s.candidate, s.now)
  action finishStop = all {
    s.online, s.closing, not(s.success), stopConfirmed,
    s' = s.with("success", true)
  }

  def maySend(candidate: bool): bool = {
    val r = selected(candidate)
    not(r.stopped) and s.now < r.installedUntil
  }
  action queue(candidate: bool): bool = all {
    maySend(candidate), not(selected(candidate).queued),
    s' = withRoute(candidate, selected(candidate).with("queued", true))
  }
  action send(candidate: bool): bool = all {
    selected(candidate).queued, maySend(candidate),
    s' = withRoute(candidate, selected(candidate).with("queued", false))
      .with("sentAfterSuccess", s.sentAfterSuccess or s.success)
  }

  action crash = all { s.online, s' = s.with("online", false) }
  action restart = all { not(s.online), s' = s.with("online", true) }
  action tick = all { s.now < 3, s' = s.with("now", s.now + 1) }
  action step = any {
    beginStop, finishStop, crash, restart, tick,
    {
      nondet candidate = Bool.oneOf()
      nondet until = Set(1, 2, 3).oneOf()
      any {
        issue(candidate, until), receiveGrant(candidate, until), stopRoute(candidate),
        receiveStopAck(candidate), queue(candidate), send(candidate)
      }
    },
    s' = s
  }

  pure def routeSafe(r: Route, now: int, success: bool): bool = all {
    r.installedUntil <= r.issuedUntil,
    not(r.stopObserved) or r.stopped,
    not(success) or r.stopped or r.issuedUntil <= now
  }
  invariant egressSafe = all {
    not(s.sentAfterSuccess), not(s.success) or s.closing,
    routeSafe(s.old, s.now, s.success), routeSafe(s.candidate, s.now, s.success)
  }
}
