module joinOutcome {
  // One authenticated Join key. The request can arrive after local cancellation.
  type Entry = {
    committed: bool, canceled: bool, clientStopped: bool, observed: bool,
    closing: bool, drained: bool, ended: bool, online: bool, reported: bool,
  }
  var e: Entry
  action init = e' = {
    committed: false, canceled: false, clientStopped: false, observed: false,
    closing: false, drained: false, ended: false, online: true, reported: false,
  }
  val mayCreate = e.online and not(e.committed or e.canceled)
  action commit = all { mayCreate, e' = e.with("committed", true) }
  action cancelLocal = e' = e.with("clientStopped", true)
  action cancelAtOwner = all {
    e.online, e.clientStopped,
    e' = if (e.committed) e.with("observed", true) else e.with("canceled", true),
  }
  action lookup = all { e.online, e.committed, e' = e.with("observed", true) }
  action leave = all {
    e.online, e.observed, e.clientStopped, e' = e.with("closing", true)
  }
  action stopOutput = all { e.closing, e' = e.with("drained", true) }
  action finish = all { e.online, e.drained, e' = e.with("ended", true) }
  action reply = all { e.online, e.ended, e' = e.with("reported", true) }
  action partition = e' = e.with("online", not(e.online))
  val allowLocalMedia = e.observed and not(e.clientStopped or e.closing)
  val status = if (e.ended) "ended" else if (e.closing) "ending"
    else if (e.committed) "active" else if (e.canceled) "NOT_FOUND" else "pending"
  action step = any { commit, cancelLocal, cancelAtOwner, lookup, leave, stopOutput, finish, reply, partition }
  invariant consistent = all {
    not(e.canceled and e.committed), not(e.observed) or e.committed,
    not(e.reported) or (e.drained and e.ended and e.closing and e.committed),
    not(e.clientStopped and allowLocalMedia),
  }
}
