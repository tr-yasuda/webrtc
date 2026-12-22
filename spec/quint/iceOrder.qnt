module iceOrder {
  // 方向、接続、交渉、ufrag の組ごとに序数を管理する。
  type Stream = { messages: int -> int, cursor: int, applied: Set[int],
    ready: bool, last: int, failed: bool }
  pure val emptyStream: Stream = { messages: Map(), cursor: 0, applied: Set(),
    ready: false, last: -1, failed: false }
  // 0 は候補の終了を表し、正の整数は候補の本文を識別する。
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
}
