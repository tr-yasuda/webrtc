module migrationTests {
  import state.* from "./state"
  import resources.* from "./resources"
  import pubsub.* from "./pubsub"
  import placement.* from "./placement"
  import migration.* from "./migration"
  import scenarios.* from "./scenarios"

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

  run rollbackTest = broadcast.then(unsubscribe(2)).then(releaseConfirmed(2)).then(prepare(0, 2))
    .then(timeout(0)).then(releaseConfirmed(2)).then(checkState(load(2) == 1 and active == Set(1)))
    .then(prepare(0, 2)).then(lose(2))
    .then(checkState(h.a == Set(0) and not(moving) and p.subs == Set(1)))
    .then(attach(1, 1)).then(checkState(active == Set(1)))
    .then(leave(0)).then(join(0)).then(publish)
    .then(checkState(p.subs == Set() and attached == Set()))

  run unaffectedTest = broadcast.then(prepare(1, 1)).then(connect(1)).then(receive(1, 1))
    .then(leave(2)).then(releaseConfirmed(2)).then(join(2)).then(subscribe(2)).then(attach(2, 2))
    .then(checkState(ready(1))).then(cutover(1)).then(reclaim(1))
    .then(checkState(active == viewers))

  run muteRaceTest = broadcast.then(prepare(1, 1)).then(connect(1)).then(receive(1, 1))
    .then(toggleMute).then(toggleMute).then(checkState(not(ready(1))))
    .then(receive(1, 1)).then(cutover(1)).then(reclaim(1))
    .then(checkState(active == viewers))

  run endpointRaceTest = broadcast.then(unsubscribe(2)).then(releaseConfirmed(2))
    .then(prepare(0, 2)).then(prepare(1, 1)).then(connect(0)).then(connect(1))
    .then(receive(0, 1)).then(receive(1, 1)).then(cutover(0))
    .then(checkState(not(ready(1)) and active == Set(1)))
    .then(receive(1, 1)).then(cutover(1)).then(reclaim(0)).then(reclaim(1))
    .then(checkState(active == Set(1) and h.a == Set(1) and h.b == Set(0)))
}
