module iceOrder {
  // A stream is scoped to one direction, connection, negotiation and ufrag.
  type Stream = { messages: int -> int, cursor: int, applied: Set[int],
    ready: bool, last: int, failed: bool }
  pure val emptyStream: Stream = { messages: Map(), cursor: 0, applied: Set(),
    ready: false, last: -1, failed: false }
  // 0 denotes end-of-candidates, positive numbers identify candidate bodies.
  pure def receive(s: Stream, current: bool, ordinal: int, body: int): Stream =
    if (not(current) or s.failed) s
    else if (s.messages.keys().contains(ordinal))
      s.with("failed", s.messages.get(ordinal) != body)
    else if ((s.last >= 0 and ordinal > s.last)
        or (body == 0 and s.messages.keys().exists(i => i > ordinal))) s.with("failed", true)
    else { ...s, messages: s.messages.put(ordinal, body), last: if (body == 0) ordinal else s.last }
  pure def deliver(s: Stream): Stream =
    if (s.failed or not(s.ready) or not(s.messages.keys().contains(s.cursor))) s
    else { ...s, cursor: s.cursor + 1, applied: s.applied.union(Set(s.messages.get(s.cursor))) }
  pure def acknowledge(saved: int, event: int, inspect: bool, durable: bool): int =
    if (not(inspect) and durable and event == saved + 1) event else saved
}
