module iceOrderTests {
  import iceOrder.* from "./iceOrder"
  pure val early = receive(emptyStream, true, 1, 0)
  pure val buffered = receive(early, true, 0, 8)
  pure val readyStream = { ...buffered, ready: true, applied: Set(8) }
  run candidateTest = assert(all {
    deliver(early.with("ready", true)).cursor == 0, deliver(buffered) == buffered,
    receive(early, false, 0, 9) == early, receive(buffered, true, 0, 8) == buffered,
    receive(buffered, true, 0, 9).failed, receive(early, true, 2, 3).failed,
    deliver(readyStream).applied == Set(8), deliver(deliver(readyStream)).applied == Set(8, 0),
    deliver(deliver(deliver(readyStream))).cursor == 2,
  })
}
