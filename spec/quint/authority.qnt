module authority {
  // Move and recovery compete for the same Member. All attempts share one SFU slot.
  pure val move = 1
  pure val recover = 2
  pure val otherRoom = 3
  pure val attempts = Set(move, recover, otherRoom)
  pure val emptySlot = 0

  type Ledger = {
    term: int, slot: int, committed: Set[int], released: Set[int],
    aborting: bool, ending: bool, departed: bool
  }
  type Runtime = {
    voters: int, running: bool, ready: int, observed: Set[int]
  }
  type Worker = { installed: int, stopped: Set[int] }

  var ledger: Ledger
  var controller: Runtime
  var worker: Worker

  action init = all {
    ledger' = {
      term: 1, slot: emptySlot, committed: Set(), released: Set(),
      aborting: false, ending: false, departed: false,
    },
    controller' = { voters: 3, running: true, ready: emptySlot, observed: Set() },
    worker' = {
      installed: emptySlot, stopped: Set() },
  }

  // Voters reachable by the current controller. A partition can separate
  // it from a majority without separating it from the media worker.
  // -1 represents loss of a majority on both sides.
  def canWrite(term: int): bool = controller.running and controller.voters >= 2 and ledger.term == term
  action partition(voters: int): bool = all {
    voters != controller.voters, controller' = controller.with("voters", voters), ledger' = ledger, worker' = worker
  }
  action crash = all {
    controller.running,
    controller' = { ...controller, running: false, ready: emptySlot, observed: Set() },
    ledger' = ledger, worker' = worker
  }
  action restart = all {
    not(controller.running),
    controller' = controller.with("running", true), ledger' = ledger, worker' = worker
  }
  action elect = all {
    ledger.term == 1, controller.voters >= 0, 3 - controller.voters >= 2,
    ledger' = ledger.with("term", 2),
    controller' = { voters: 3 - controller.voters, running: true, ready: emptySlot, observed: Set() },
    worker' = worker,
  }

  def eligible(attempt: int): bool = attempt == otherRoom or not(ledger.ending)
  def available(term: int, attempt: int): bool = all {
    canWrite(term), eligible(attempt), ledger.slot == emptySlot, not(ledger.released.contains(attempt))
  }
  action reserve(term: int, attempt: int): bool = all {
    available(term, attempt),
    ledger' = ledger.with("slot", attempt), controller' = controller, worker' = worker,
  }

  // A previously dispatched command can arrive after a controller crash or
  // cancellation. A stop is a durable fence even if no install has arrived.
  def issued(attempt: int): bool = ledger.slot == attempt or ledger.released.contains(attempt)
  action install(attempt: int): bool = all {
    issued(attempt), not(worker.stopped.contains(attempt)), worker.installed == emptySlot,
    worker' = worker.with("installed", attempt), controller' = controller, ledger' = ledger,
  }
  action confirm(attempt: int): bool = all {
    controller.running, not(ledger.aborting),
    ledger.slot == attempt, worker.installed == attempt, eligible(attempt),
    controller' = controller.with("ready", attempt), ledger' = ledger, worker' = worker,
  }
  def canCommit(term: int, attempt: int): bool = all {
    canWrite(term), not(ledger.aborting),
    ledger.slot == attempt, controller.ready == attempt, eligible(attempt),
    not(ledger.committed.contains(attempt))
  }
  action commit(term: int, attempt: int): bool = all {
    canCommit(term, attempt),
    ledger' = ledger.with("committed", ledger.committed.union(Set(attempt))),
    worker' = worker, controller' = controller,
  }
  action lookup(attempt: int): bool = all {
    canWrite(ledger.term), ledger.committed.contains(attempt),
    controller' = controller.with("observed", controller.observed.union(Set(attempt))),
    ledger' = ledger, worker' = worker,
  }
  action leave = all {
    canWrite(ledger.term), not(ledger.ending),
    ledger' = ledger.with("ending", true), controller' = controller, worker' = worker
  }
  action cancelCandidate = all {
    canWrite(ledger.term), ledger.slot != emptySlot,
    not(ledger.committed.contains(ledger.slot)), not(ledger.aborting),
    ledger' = ledger.with("aborting", true), controller' = controller, worker' = worker
  }
  action stop(attempt: int): bool = all {
    (ledger.aborting or (ledger.ending and attempt != otherRoom)),
    ledger.slot == attempt, not(worker.stopped.contains(attempt)),
    worker' = {
      installed: if (worker.installed == attempt) emptySlot else worker.installed,
      stopped: worker.stopped.union(Set(attempt))
    },
    controller' = controller, ledger' = ledger
  }
  action release(term: int, attempt: int): bool = all {
    canWrite(term), ledger.slot == attempt, worker.stopped.contains(attempt),
    ledger' = { ...ledger, slot: emptySlot, aborting: false, released: ledger.released.union(Set(attempt)) },
    controller' = controller.with("ready", emptySlot), worker' = worker,
  }
  action finish = all {
    canWrite(ledger.term), ledger.ending, not(ledger.departed), not(Set(move, recover).contains(ledger.slot)),
    ledger' = ledger.with("departed", true), controller' = controller, worker' = worker,
  }

  action step = {
    nondet term = Set(1, 2).oneOf()
    nondet attempt = attempts.oneOf()
    nondet voters = Set(-1, 0, 1, 2, 3).oneOf()
    any {
      partition(voters), crash, restart, elect,
      reserve(term, attempt), install(attempt), confirm(attempt),
      commit(term, attempt), lookup(attempt),
      leave, cancelCandidate, stop(attempt), release(term, attempt), finish
    }
  }

  invariant recorded = controller.observed.subseteq(ledger.committed)
  invariant durable = all {
    ledger.committed.subseteq(ledger.released.union(Set(ledger.slot))),
    ledger.released.subseteq(worker.stopped),
    not(ledger.committed.contains(move) and ledger.committed.contains(recover)),
  }
  invariant exclusive = all {
    worker.installed == emptySlot or worker.installed == ledger.slot,
    not(worker.stopped.contains(worker.installed)),
    not(ledger.released.contains(ledger.slot)),
  }
  invariant finality = not(ledger.departed) or
    (ledger.ending and not(Set(move, recover).contains(worker.installed)))
}
