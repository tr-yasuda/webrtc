module scenarios {
  import state.* from "./state"
  import resources.* from "./resources"
  import pubsub.* from "./pubsub"
  import placement.* from "./placement"
  import migration.* from "./migration"

  action checkState(condition: bool): bool = all { assert(condition), p' = p, h' = h, m' = m }

  run broadcast = init.then(createRoom).then(join(0)).then(join(1)).then(join(2))
    .then(publish).then(attach(0, 1))
    .then(subscribe(1)).then(attach(1, 2))
    .then(subscribe(2)).then(attach(2, 2))
}
