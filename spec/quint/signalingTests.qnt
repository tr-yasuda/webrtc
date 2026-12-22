module signalingTests {
  import signaling.* from "./signaling"
  action checkState(ok: bool): bool = all { assert(ok), s' = s }

  run lostJoinResponseTest = init.then(replace(1)).then(disconnect(1))
    .then(checkState(current(2) and not(current(1)) and not(mayReplace(1)) and s.media))

  run signalOnlyTest = init.then(disconnect(1)).then(tick).then(replace(1)).then(disconnect(1))
    .then(checkState(current(2) and s.remaining == 0 and s.media))

  run duplicateCloseTest = init.then(disconnect(1)).then(tick).then(disconnect(1)).then(tick)
    .then(checkState(not(s.media) and not(mayReplace(1))))
}
