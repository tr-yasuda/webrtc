module eventAckTests {
  import eventAck.* from "./eventAck"
  run gapTest = assert(all {
    acknowledge(0, 2, false, true) == 0, acknowledge(0, 1, true, true) == 0,
    acknowledge(0, 1, false, false) == 0, acknowledge(0, 1, false, true) == 1,
    acknowledge(1, 1, false, true) == 1, acknowledge(1, 2, false, true) == 2,
  })
}
