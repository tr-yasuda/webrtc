module drainTests {
  import state.* from "./state"
  import resources.* from "./resources"
  import pubsub.* from "./pubsub"
  import placement.* from "./placement"
  import migration.* from "./migration"
  import scenarios.* from "./scenarios"

  run capacityTest = broadcast.then(drain(1))
    .then(checkState(load(2) == capacity(2) and active == viewers))
    .then(unsubscribe(2)).then(checkState(not(canPrepare(0, 2))))
    .then(releaseConfirmed(2)).then(prepare(0, 2)).then(connect(0))
    .then(receive(0, 1)).then(cutover(0)).then(reclaim(0)).then(stop(1))
    .then(checkState(active == Set(1) and h.b == Set(0, 1)))

  run cancelDrainTest = broadcast.then(drain(2)).then(prepare(1, 1))
    .then(connect(1)).then(receive(1, 1)).then(resume(2))
    .then(checkState(not(ready(1)) and not(moving) and h.b == viewers and load(1) == 2))
    .then(releaseConfirmed(1)).then(checkState(load(1) == 1 and active == viewers))

  run postponeTest = broadcast.then(drain(1)).then(drain(2))
    .then(resume(1)).then(resume(2)).then(checkState(active == viewers))

  run cleanupTest = broadcast.then(drain(2))
    .then(prepare(1, 1)).then(connect(1)).then(receive(1, 1)).then(cutover(1))
    .then(checkState(load(2) == 2 and active == viewers and h.oldB == Set(1)))
    .then(unsubscribe(2)).then(releaseConfirmed(2)).then(checkState(load(2) == 1 and relays == Set()))
    .then(reclaim(1)).then(stop(2)).then(checkState(active == Set(1)))

  run concurrentDrainTest = broadcast.then(drain(2))
    .then(prepare(1, 1)).then(prepare(2, 1))
    .then(checkState(load(1) == 3 and active == viewers))
    .then(connect(1)).then(connect(2)).then(receive(1, 1)).then(receive(2, 2))
    .then(cutover(2)).then(cutover(1))
    .then(checkState(load(2) == 2 and active == viewers))
    .then(reclaim(1)).then(reclaim(2)).then(stop(2))
    .then(checkState(h.a == members and active == viewers))

  run lastSlotTest = broadcast.then(prepare(1, 1)).then(connect(1))
    .then(receive(1, 1)).then(cutover(1)).then(reclaim(1))
    .then(checkState(canPrepare(0, 2) and canPrepare(1, 2)))
    .then(prepare(0, 2)).then(checkState(not(canPrepare(1, 2)) and active == viewers))
    .then(timeout(0)).then(checkState(not(canPrepare(1, 2))))
    .then(releaseConfirmed(2)).then(checkState(canPrepare(1, 2) and active == viewers))
}
