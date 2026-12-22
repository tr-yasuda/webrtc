module relayPacket {
  import deadlines.* from "./deadlines"
  pure def fragments(bytes: int, limit: int): int =
    if (bytes <= 0 or bytes > 4096 or limit <= 36 or bytes > (limit - 36) * 8) 0
    else (bytes + limit - 37) / (limit - 36)
  type Packet = { epoch: int, serial: int, layer: int, count: int }
  type Assembly = { packet: Packet, since: int, parts: Set[int], bytes: int }
  type Relay = { epoch: int, opened: bool, highest: int, completed: Set[int],
    pending: int, until: int }
  pure def eligible(r: Relay, p: Packet, existing: bool): bool = all {
    r.opened, r.epoch == p.epoch, p.serial >= 0, p.serial >= r.highest - 4095,
    not(r.completed.contains(p.serial)), existing or r.pending < 256, p.count >= 1, p.count <= 8,
  }
  pure def addPart(r: Relay, a: Assembly, p: Packet, index: int, bytes: int, now: int): Assembly =
    if (not(eligible(r, p, true)) or a.packet != p or now >= earlier(a.since + 40, r.until)
        or index < 0 or index >= p.count or a.parts.contains(index)
        or bytes <= 0 or a.bytes + bytes > 4096) a
    else { ...a, parts: a.parts.union(Set(index)), bytes: a.bytes + bytes }
  pure def complete(r: Relay, a: Assembly, now: int, matchesRtp: bool): bool =
    eligible(r, a.packet, true) and matchesRtp and a.parts.size() == a.packet.count
      and now < earlier(a.since + 40, r.until)
}
