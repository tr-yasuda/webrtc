module joinOutcomeTests {
  import joinOutcome.* from "./joinOutcome"
  action check(ok: bool): bool = all { assert(ok), e' = e }
  run cancelFirstTest = init.then(cancelLocal).then(cancelAtOwner).then(partition).then(partition)
    .then(check(status == "NOT_FOUND" and not(mayCreate)))
  run commitFirstTest = init.then(commit).then(partition).then(cancelLocal).then(partition)
    .then(cancelAtOwner).then(check(not(allowLocalMedia) and not(mayCreate)))
    .then(leave).then(check(status == "ending" and not(e.reported)))
    .then(partition).then(stopOutput).then(partition).then(finish).then(reply)
    .then(lookup).then(check(status == "ended" and e.reported and not(allowLocalMedia)))
  run lateJoinTest = init.then(cancelLocal).then(commit).then(lookup)
    .then(check(not(allowLocalMedia))).then(leave).then(stopOutput).then(finish).then(reply)
  run prematureFinishTest = init.then(commit).then(cancelLocal).then(cancelAtOwner).then(leave)
    .then(finish.fail())
}
