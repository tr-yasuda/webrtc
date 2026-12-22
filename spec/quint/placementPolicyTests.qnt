module placementPolicyTests {
  import placementPolicy.* from "./placementPolicy"
  pure val a = { id: 1, ready: true, draining: false, relays: 1,
    resources: Set({ used: 1, extra: 1, capacity: 4 }, { used: 5, extra: 1, capacity: 10 }) }
  pure val b = { ...a, id: 2, relays: 0, resources: Set({ used: 6, extra: 1, capacity: 10 }) }
  run placementTest = assert(all {
    choose(Set(a,b)) == Set(a),
    choose(Set(a, b.with("resources", a.resources))) == Set(b.with("resources", a.resources)),
    choose(Set(a, a.with("id", 2))) == Set(a),
    choose(Set(a.with("draining", true), b.with("ready", false))) == Set(),
    not(fits(a.with("resources", a.resources.union(Set({ used: 4, extra: 1, capacity: 4 }))))),
    not(canTerminate(true, 0, 1)), not(canTerminate(true, 1, 0)), canTerminate(true, 0, 0),
    occupied(true, false).turn, occupied(false, true).sfu,
  })
  pure val ticket = { recovery: false, tenant: 1, seq: 2 }
  run fairnessTest = assert(all {
    precedes(ticket.with("recovery", true), ticket, 1),
    precedes(ticket.with("tenant", 2), ticket, 1),
    precedes(ticket, ticket.with("tenant", 2), 2),
    precedes(ticket, ticket.with("seq", 3), 1),
  })
}
