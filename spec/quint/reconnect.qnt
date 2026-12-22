module reconnect {
  import admission.* from "./admission"

  // Two requests race to replace the same connection. IDs include the attempt,
  // so a timed-out attempt cannot be confused with a later one.
  pure val requests = Set(1, 2)
  pure val none = -1
  type Session = {
    now: int, epoch: int, joined: bool, current: int, candidate: int,
    muted: bool, sending: bool, exited: bool,
    deadline: int, grace: int, checked: Set[int], used: Set[int], allocated: Set[int]
  }
  var s: Session
  action init = s' = {
    now: 0, epoch: 0, joined: true, current: 0, candidate: none, deadline: 0, grace: 0,
    muted: false, sending: true, exited: false,
    checked: Set(), used: Set(), allocated: Set(0)
  }

  def admissible(i: int, g: Grant): bool = all {
    requests.contains(i), not(s.used.contains(i)), s.joined, allowed(g, s.now, s.epoch)
  }
  action verify(i: int, g: Grant): bool = all {
    g == original, admissible(i, g), not(s.checked.contains(i)),
    s' = s.with("checked", s.checked.union(Set(i)))
  }

  // A local check may be stale by the time the Room owner receives the request.
  def reservable(i: int): bool = all {
    s.checked.contains(i), admissible(i, original), s.candidate == none, s.allocated.size() < 2
  }
  action reserve(i: int): bool = all {
    reservable(i),
    s' = { ...s, candidate: i, deadline: s.now + 2,
      allocated: s.allocated.union(Set(i)), used: s.used.union(Set(i)) }
  }
  def committable(i: int): bool = all {
    s.candidate == i, i != none, s.joined, allowed(original, s.now, s.epoch),
    not(s.exited), s.now < s.deadline
  }
  action activate(i: int): bool = all {
    committable(i),
    s' = { ...s, current: i, sending: not(s.muted), candidate: none, grace: 0, epoch: s.epoch + 1 }
  }
  action abandon(i: int): bool = all {
    i != none, s.candidate == i, s' = s.with("candidate", none)
  }
  def currentId(i: int): bool = i != none and s.current == i
  action close(i: int): bool = all {
    currentId(i), s' = { ...s, current: none, sending: false, grace: if (s.grace > 0) s.grace else 2 }
  }
  action silentLoss = all {
    s.current != none, s.grace == 0, s' = s.with("grace", 2)
  }
  action mute = all {
    s.joined, not(s.muted), s' = { ...s, muted: true, sending: false }
  }
  // The user's choice takes effect locally even if Leave cannot reach the Room.
  action exitOffline = all {
    s.joined, not(s.exited),
    s' = { ...s, exited: true, sending: false, grace: if (s.grace > 0) s.grace else 2 }
  }
  action revoke = all {
    s.joined,
    s' = { ...s, joined: false, sending: false, grace: 0, epoch: s.epoch + 1, current: none, candidate: none }
  }
  action tick = {
    val time = if (s.now < original.expires) s.now + 1 else s.now
    val expired = s.grace == 1
    all {
      s.now < original.expires or s.grace > 0,
      s' = { ...s, now: time,
        grace: if (s.grace > 0) s.grace - 1 else 0,
        sending: s.sending and not(expired),
        joined: s.joined and not(expired),
        current: if (expired) none else s.current,
        epoch: if (expired) s.epoch + 1 else s.epoch,
        candidate: if (expired or time >= s.deadline or time >= original.expires)
          none else s.candidate }
    }
  }
  val live = Set(s.current, s.candidate).exclude(Set(none))
  val garbage = s.allocated.exclude(live)
  action sweep = all { garbage != Set(), s' = s.with("allocated", live) }

  action step = any {
    { nondet i = requests.oneOf() verify(i, original) },
    { nondet i = requests.oneOf() reserve(i) },
    { nondet i = requests.oneOf() activate(i) },
    { nondet i = requests.oneOf() abandon(i) },
    { nondet i = Set(0, 1, 2).oneOf() close(i) },
    mute, exitOffline, silentLoss, tick, revoke, sweep,
    all { s.now == original.expires, s' = s }
  }

  invariant microphone = not(s.sending) or (s.joined and not(s.muted) and not(s.exited) and s.current != none)
  invariant departed = s.joined or (s.current == none and s.candidate == none)
  invariant bounded = live.subseteq(s.allocated) and s.allocated.size() <= 2
  invariant ownership = all {
    s.joined or live == Set(),
    s.candidate == none or s.exited or committable(s.candidate),
    s.current == none or s.current == 0 or (s.used.contains(s.current) and s.epoch == 1)
  }
  val settled = all {
    garbage == Set(), s.candidate == none, s.grace == 0,
    not(s.joined) or (not(s.exited) and s.current != none)
  }
  temporal reclaimed = (weakFair(tick, s) and weakFair(sweep, s)).implies(
    eventually(always(settled)))
}
