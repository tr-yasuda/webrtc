module scenarios {
  import state.* from "./state"
  import resources.* from "./resources"
  import pubsub.* from "./pubsub"
  import placement.* from "./placement"
  import migration.* from "./migration"

  action checkState(condition: bool): bool = all { assert(condition), p' = p, h' = h, m' = m }

  run roomOnlyTest = init.then(createRoom).then(join(0)).then(join(1))
    .then(checkState(attached == Set() and not(moving)))

  run broadcast = init.then(createRoom).then(join(0)).then(join(1)).then(join(2))
    .then(publish).then(attach(0, 1))
    .then(subscribe(1)).then(attach(1, 2))
    .then(subscribe(2)).then(attach(2, 2))

  run sharingTest = broadcast
    .then(checkState(active == viewers and relays == Set(2)))
    .then(unsubscribe(1)).then(releaseConfirmed(2))
    .then(checkState(active == Set(2) and relays == Set(2)))
    .then(unsubscribe(2)).then(releaseConfirmed(2))
    .then(checkState(relays == Set() and load(2) == 0 and attached == Set(0)))
    .then(unpublish)
    .then(checkState(attached == Set()))

  run replaceTest = broadcast.then(drain(2))
    .then(prepare(1, 1)).then(connect(1)).then(receive(1, 1)).then(cutover(1)).then(reclaim(1))
    .then(checkState(relays == Set(2) and active == viewers))
    .then(prepare(2, 1)).then(connect(2)).then(receive(2, 2)).then(cutover(2)).then(reclaim(2))
    .then(stop(2))
    .then(checkState(active == viewers and h.a == members and h.down == Set(2)))

  run publisherTest = broadcast.then(prepare(1, 1)).then(connect(1))
    .then(receive(1, 1)).then(cutover(1)).then(reclaim(1))
    .then(prepare(0, 2)).then(connect(0)).then(receive(0, 2))
    .then(checkState(affected(0) == viewers and m.fromSource == Set(2)))
    .then(receive(0, 1)).then(cutover(0)).then(reclaim(0))
    .then(checkState(active == viewers and relays == Set(1) and h.b == Set(0, 2)))

  run idlePublisherTest = init.then(createRoom).then(join(0)).then(publish)
    .then(attach(0, 1)).then(drain(1)).then(prepare(0, 2)).then(connect(0))
    .then(cutover(0)).then(reclaim(0)).then(stop(1))
    .then(checkState(p.published and h.b == Set(0) and relays == Set()))

  run capacityTest = broadcast.then(drain(1))
    .then(checkState(load(2) == capacity(2) and active == viewers))
    .then(unsubscribe(2)).then(checkState(not(canPrepare(0, 2))))
    .then(releaseConfirmed(2)).then(prepare(0, 2)).then(connect(0))
    .then(receive(0, 1)).then(cutover(0)).then(reclaim(0)).then(stop(1))
    .then(checkState(active == Set(1) and h.b == Set(0, 1)))

  run mutedTest = broadcast.then(toggleMute).then(drain(2))
    .then(prepare(2, 1)).then(connect(2)).then(cutover(2)).then(reclaim(2))
    .then(prepare(1, 1)).then(connect(1)).then(cutover(1)).then(reclaim(1))
    .then(stop(2)).then(toggleMute).then(checkState(active == viewers))

  run cancelTest = broadcast.then(prepare(1, 1)).then(connect(1))
    .then(receive(1, 1)).then(unsubscribe(1))
    .then(releaseConfirmed(1)).then(releaseConfirmed(2))
    .then(checkState(not(moving) and active == Set(2) and load(1) == 1))
    .then(subscribe(1)).then(attach(1, 1))
    .then(prepare(0, 2)).then(connect(0)).then(unpublish)
    .then(checkState(not(moving) and attached == Set() and p.subs == Set()))

  run recoveryTest = broadcast.then(prepare(1, 1)).then(connect(1)).then(lose(1))
    .then(checkState(active == Set() and p.subs == viewers and not(moving)))
    .then(restart(1)).then(attach(0, 1))
    .then(checkState(active == viewers)).then(lose(2))
    .then(attach(1, 1)).then(attach(2, 1))
    .then(checkState(active == viewers and h.a == members))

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

  run rollbackTest = broadcast.then(unsubscribe(2)).then(releaseConfirmed(2)).then(prepare(0, 2))
    .then(timeout(0)).then(releaseConfirmed(2)).then(checkState(load(2) == 1 and active == Set(1)))
    .then(prepare(0, 2)).then(lose(2))
    .then(checkState(h.a == Set(0) and not(moving) and p.subs == Set(1)))
    .then(attach(1, 1)).then(checkState(active == Set(1)))
    .then(leave(0)).then(join(0)).then(publish)
    .then(checkState(p.subs == Set() and attached == Set()))
  run concurrentDrainTest = broadcast.then(drain(2))
    .then(prepare(1, 1)).then(prepare(2, 1))
    .then(checkState(load(1) == 3 and active == viewers))
    .then(connect(1)).then(connect(2)).then(receive(1, 1)).then(receive(2, 2))
    .then(cutover(2)).then(cutover(1))
    .then(checkState(load(2) == 2 and active == viewers))
    .then(reclaim(1)).then(reclaim(2)).then(stop(2))
    .then(checkState(h.a == members and active == viewers))

  run unaffectedTest = broadcast.then(prepare(1, 1)).then(connect(1)).then(receive(1, 1))
    .then(leave(2)).then(releaseConfirmed(2)).then(join(2)).then(subscribe(2)).then(attach(2, 2))
    .then(checkState(ready(1))).then(cutover(1)).then(reclaim(1))
    .then(checkState(active == viewers))

  run muteRaceTest = broadcast.then(prepare(1, 1)).then(connect(1)).then(receive(1, 1))
    .then(toggleMute).then(toggleMute).then(checkState(not(ready(1))))
    .then(receive(1, 1)).then(cutover(1)).then(reclaim(1))
    .then(checkState(active == viewers))

  run lastSlotTest = broadcast.then(prepare(1, 1)).then(connect(1))
    .then(receive(1, 1)).then(cutover(1)).then(reclaim(1))
    .then(checkState(canPrepare(0, 2) and canPrepare(1, 2)))
    .then(prepare(0, 2)).then(checkState(not(canPrepare(1, 2)) and active == viewers))
    .then(timeout(0)).then(checkState(not(canPrepare(1, 2))))
    .then(releaseConfirmed(2)).then(checkState(canPrepare(1, 2) and active == viewers))

  run endpointRaceTest = broadcast.then(unsubscribe(2)).then(releaseConfirmed(2))
    .then(prepare(0, 2)).then(prepare(1, 1)).then(connect(0)).then(connect(1))
    .then(receive(0, 1)).then(receive(1, 1)).then(cutover(0))
    .then(checkState(not(ready(1)) and active == Set(1)))
    .then(receive(1, 1)).then(cutover(1)).then(reclaim(0)).then(reclaim(1))
    .then(checkState(active == Set(1) and h.a == Set(1) and h.b == Set(0)))
}
