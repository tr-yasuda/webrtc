module authorityTests {
  import authority.* from "./authority"

  action expectState(ok: bool): bool = all {
    assert(ok), ledger' = ledger, worker' = worker, controller' = controller
  }
  run pending = init.then(reserve(1, move)).then(install(move)).then(confirm(move))
  run timeoutTest = pending.then(cancelCandidate).then(crash).then(restart)
    .then(stop(move)).then(release(1, move)).then(reserve(1, recover))
    .then(install(recover)).then(confirm(recover)).then(commit(1, recover))
    .then(expectState(ledger.committed == Set(recover) and worker.installed == recover))
  run noMajorityTest = pending.then(partition(-1))
    .then(expectState(not(canWrite(1)) and not(canWrite(2)) and worker.installed == move))
    .then(partition(2)).then(commit(1, move))
  run separatedTest = pending.then(partition(1))
    .then(expectState(not(canCommit(1, move)) and worker.installed == move))
    .then(elect).then(confirm(move))
    .then(expectState(not(canCommit(1, move)) and canCommit(2, move)))
    .then(commit(2, move)).then(lookup(move))
  run beforeCommitTest = pending.then(crash).then(restart)
    .then(expectState(ledger.committed == Set() and not(canCommit(1, move))))
    .then(confirm(move)).then(commit(1, move))
  run lostResponseTest = pending.then(commit(1, move)).then(crash).then(restart)
    .then(lookup(move)).then(lookup(move))
    .then(expectState(controller.observed == Set(move) and not(available(1, recover))))
  run lastSlotTest = init.then(reserve(1, recover))
    .then(expectState(not(available(1, otherRoom)) and not(available(1, move))))
  run lateCommandTest = init.then(reserve(1, move)).then(leave).then(stop(move))
    .then(crash).then(restart).then(release(1, move)).then(reserve(1, otherRoom))
    .then(install(otherRoom)).then(finish)
    .then(expectState(worker.stopped.contains(move) and worker.installed == otherRoom and ledger.departed))
  run leaveBeforeCommitTest = pending.then(leave).then(partition(0)).then(elect)
    .then(expectState(not(canCommit(2, move)) and not(ledger.departed)))
    .then(stop(move)).then(release(2, move)).then(finish)
}
