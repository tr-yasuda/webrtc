module relayPacketTests {
  import relayPacket.* from "./relayPacket"
  pure val packet = { epoch: 2, serial: 1, layer: 0, count: 2 }
  pure val relay = { epoch: 2, opened: true, highest: 4096, completed: Set(), pending: 256, until: 100 }
  pure val first = { packet: packet, since: 10, parts: Set(1), bytes: 100 }
  pure val done = addPart(relay, first, packet, 0, 50, 49)
  run windowTest = assert(all {
    fragments(4096, 548) == 8, fragments(4096, 547) == 0, fragments(4097, 1200) == 0,
    not(eligible(relay, packet, false)), eligible(relay, packet, true),
    not(eligible(relay, packet.with("serial", 0), true)),
    not(eligible(relay, packet.with("epoch", 1), true)),
    not(eligible(relay.with("opened", false), packet, true)),
    not(eligible(relay.with("completed", Set(1)), packet, true)),
  })
  run reassemblyTest = assert(all {
    complete(relay, done, 49, true), not(complete(relay, done, 50, true)),
    not(complete(relay.with("until", 49), done, 49, true)), not(complete(relay, done, 49, false)),
    addPart(relay, first, packet, 1, 100, 30) == first,
    addPart(relay, first, packet.with("layer", 1), 0, 50, 49) == first,
    addPart(relay, first, packet, 0, 50, 50) == first,
  })
}
