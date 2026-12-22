module transportTests {
  import transport.* from "./transport"
  pure val connected = { ice: true, dtls: true, fingerprintMatches: true, pcConnected: true, latestAnswer: true }
  pure val route = { subscription: 1, route: 4, connection: 2, negotiation: 1, mid: 3 }
  pure val initial = { frames: 0, samples: 0, concealed: 0 }
  run trialTest = assert(all {
    canSend(connected, true, true, true, false, true),
    not(canSend(connected, false, true, true, true, false)),
    not(canSend(connected, true, true, false, false, true)),
    not(ready(connected.with("fingerprintMatches", false))),
    not(ready(connected.with("latestAnswer", false))),
    not(progressed(false, initial, { frames: 1, samples: 100, concealed: 100 })),
    progressed(false, initial, { frames: 0, samples: 100, concealed: 99 }),
    progressed(true, initial, initial.with("frames", 1)),
  })
  run cutoverTest = assert(all {
    confirmed(route, route, true, false),
    not(confirmed(route, route.with("route", 3), true, false)),
    not(confirmed(route, route.with("negotiation", 2), true, false)),
    not(confirmed(route, route, true, true)), not(confirmed(route, route, false, false)),
    canSwitch(Set(1,2,3), Set(1), Set(2), Set(3)),
    not(canSwitch(Set(1,2,3), Set(), Set(2), Set(3))),
  })
  run firstConnectionTest = assert(all {
    adopt(connected, true, true, true, false, false),
    not(adopt(connected, true, true, true, true, false)),
    not(adopt(connected, true, false, true, false, true)),
    missingTrack(true, false, 30000, true) == "wait",
    missingTrack(true, true, 15000, true) == "checkBindingAndRequestKeyframe",
    missingTrack(true, true, 30000, true) == "failSubscription",
    missingTrack(false, true, 1, true) == "recover",
  })
}
