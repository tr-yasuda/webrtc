module bandwidthTests {
  import bandwidth.* from "./bandwidth"
  run rrTest = assert(all {
    feedback(true, true) == "ccfb", feedback(false, true) == "twcc", feedback(false, false) == "rr",
    rr(startKbps, 10, 100) == 210, rr(300, 2, 100) == 315, rr(300, 3, 100) == 300,
    rr(300, 0, 0) == 300, rr(32, 1, 1) == 32, rr(1999, 0, 1) == 2000,
    available(2000, 1000, 100, 50, false) == 700, available(2000, 1000, 100, 50, true) == 0,
  })
  pure val camera = Set({ rank: 1, ceiling: 180, observed: 130 }, { rank: 2, ceiling: 500, observed: 520 })
  run layerTest = assert(all {
    chooseLayer(camera, 179) == 0, chooseLayer(camera, 500) == 1, chooseLayer(camera, 520) == 2,
    switchLayer(1, 2, 9 * periodMs, true, false) == 1, switchLayer(1, 2, 2000, true, false) == 2,
    switchLayer(2, 1, 0, false, true) == 0, switchLayer(2, 1, 0, true, false) == 1,
    inTime(true, 60), not(inTime(true, 61)), inTime(false, 120), not(inTime(false, 121)),
  })
}
