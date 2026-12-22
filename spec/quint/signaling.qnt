module signaling {
  // Socket IDs increase on successful authentication. A media connection
  // survives a signaling outage until the shared recovery deadline.
  type Session = { owner: int, connected: bool, remaining: int, media: bool, staleEffect: bool }
  var s: Session

  action init = s' = { owner: 1, connected: true, remaining: 0, media: true, staleEffect: false }
  def current(socket: int): bool = socket == s.owner and s.connected
  action disconnect(socket: int): bool = s' = if (current(socket))
    { ...s, connected: false, remaining: 2, staleEffect: socket != s.owner }
    else s

  // Authentication and ownership transfer are one conditional update.
  def mayReplace(expected: int): bool = s.media and expected == s.owner and expected < 3
  action replace(expected: int): bool = all {
    mayReplace(expected),
    s' = { ...s, owner: expected + 1, connected: true, remaining: 0 },
  }
  action tick = all {
    s.remaining > 0,
    s' = { ...s, remaining: s.remaining - 1, media: s.remaining > 1 },
  }
  action step = {
    nondet socket = Set(1, 2, 3).oneOf()
    any { disconnect(socket), replace(socket), tick }
  }

  invariant continuity = not(s.staleEffect) and (s.media == (s.connected or s.remaining > 0))
}
