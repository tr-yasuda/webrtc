module capacityTests {
  import capacity.* from "./capacity"
  pure val full = { members: 128, publications: 512, own: 4, subscriptions: 64 }
  run saturationTest = assert(all {
    Set("join", "publish", "subscribe").forall(op => admit(op, full, false, true, true) == "RESOURCE_LIMIT"),
    admit("subscribe", full, true, true, false) == "replay",
    admit("subscribe", full, true, false, true) == "IDEMPOTENCY_CONFLICT",
    admit("stop", full, false, true, false) == "reserved",
    admit("publish", full.with("own", 3), false, true, true) == "RESOURCE_LIMIT",
    admit("publish", full.with("publications", 511), false, true, true) == "RESOURCE_LIMIT",
    admit("subscribe", full.with("subscriptions", 63), false, true, true) == "commit",
    addBinding(1048576, 256, false, false) == "apply",
    addBinding(1048577, 256, true, true) == "cancelCandidate",
    addBinding(100, 257, false, true) == "migrate",
    addBinding(100, 257, false, false) == "RESOURCE_LIMIT",
  })
}
