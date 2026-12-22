module replayTests {
  import replay.* from "./replay"
  action checkState(ok: bool): bool = all {
    assert(ok), s' = s, msg' = msg, violation' = violation
  }
  run lateSubscribeTest = init.then(queue("subscribe")).then(local("leave"))
    .then(rejoin).then(deliver).then(checkState(not(s.sub) and s.joined))
  run duplicateTest = init.then(queue("subscribe")).then(deliver).then(deliver)
    .then(checkState(s.sub and s.rev == 1))
  run lateFrameTest = init.then(local("subscribe")).then(queue("send"))
    .then(checkState(accepted)).then(local("cancel")).then(local("subscribe"))
    .then(deliver).then(checkState(not(accepted) and s.sub and not(violation)))
  run lateReadyTest = init.then(local("subscribe")).then(beginMove).then(queue("ready"))
    .then(local("cancel")).then(deliver).then(checkState(not(s.switched) and not(s.sub)))
  run retryMoveTest = init.then(local("subscribe")).then(beginMove).then(queue("ready"))
    .then(abortMove).then(beginMove).then(deliver)
    .then(checkState(s.preparing and not(s.switched))).then(local("ready"))
    .then(checkState(s.switched and s.sub))
  run lateCancelTest = init.then(local("subscribe")).then(queue("cancel"))
    .then(local("cancel")).then(local("subscribe")).then(deliver)
    .then(checkState(s.sub and not(accepted)))
  run reconnectTest = init.then(local("subscribe")).then(local("disconnect"))
    .then(checkState(s.sub and not(s.online))).then(reconnect)
    .then(queue("send")).then(checkState(accepted and s.sub))
  run lateDisconnectTest = init.then(local("subscribe")).then(beginMove)
    .then(queue("disconnect")).then(local("ready")).then(deliver)
    .then(checkState(s.switched and s.online and s.joined and s.sub))
}
