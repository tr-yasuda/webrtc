module joinCommitTests {
  type Entry = { version: int, owner: int, lost: bool }
  pure val empty = { version: 0, owner: 0, lost: false }
  pure def commit(s: Entry, expected: int, socket: int): Entry =
    if (s.version == expected) { version: expected + 1, owner: socket, lost: false } else s
  pure def reconcile(s: Entry, expected: int, socket: int): Entry =
    if (s.version == expected) s.with("version", expected + 1)
    else if (s.owner == socket) { ...s, version: s.version + 1, lost: true }
    else s
  pure val joined = commit(empty, 0, 1)
  pure val retried = commit(joined, 1, 2)

  run uncertainJoinTest = assert(all {
    reconcile(joined, 0, 1).lost,
    commit(reconcile(empty, 0, 1), 0, 1).owner == 0,
    reconcile(retried, 0, 1) == retried,
  })
}
