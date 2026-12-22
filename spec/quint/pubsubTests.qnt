module pubsubTests {
  import state.* from "./state"
  import resources.* from "./resources"
  import pubsub.* from "./pubsub"
  import placement.* from "./placement"
  import migration.* from "./migration"
  import scenarios.* from "./scenarios"

  run roomOnlyTest = init.then(createRoom).then(join(0)).then(join(1))
    .then(checkState(attached == Set() and not(moving)))

  run sharingTest = broadcast
    .then(checkState(active == viewers and relays == Set(2)))
    .then(unsubscribe(1)).then(releaseConfirmed(2))
    .then(checkState(active == Set(2) and relays == Set(2)))
    .then(unsubscribe(2)).then(releaseConfirmed(2))
    .then(checkState(relays == Set() and load(2) == 0 and attached == Set(0)))
    .then(unpublish)
    .then(checkState(attached == Set()))

  run idlePublisherTest = init.then(createRoom).then(join(0)).then(publish)
    .then(attach(0, 1)).then(drain(1)).then(prepare(0, 2)).then(connect(0))
    .then(cutover(0)).then(reclaim(0)).then(stop(1))
    .then(checkState(p.published and h.b == Set(0) and relays == Set()))
}
