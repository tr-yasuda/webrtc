module placementPolicy {
  type Load = { used: int, extra: int, capacity: int }
  type Node = { id: int, ready: bool, draining: bool, resources: Set[Load], relays: int }
  pure def fits(n: Node): bool = all {
    n.ready, not(n.draining), n.resources != Set(),
    n.resources.forall(r => r.capacity > 0 and r.used + r.extra <= r.capacity),
  }
  pure def lowerPeak(a: Node, b: Node): bool =
    a.resources.forall(x => b.resources.exists(y =>
      (x.used + x.extra) * y.capacity < (y.used + y.extra) * x.capacity))
  pure def prefer(a: Node, b: Node): bool =
    lowerPeak(a, b) or (not(lowerPeak(b, a))
      and (a.relays < b.relays or (a.relays == b.relays and a.id < b.id)))
  pure def choose(pool: Set[Node]): Set[Node] = {
    val ok = pool.filter(n => fits(n))
    ok.filter(n => not(ok.exists(other => prefer(other, n))))
  }
  type Ticket = { recovery: bool, tenant: int, seq: int }
  pure def precedes(a: Ticket, b: Ticket, lastTenant: int): bool =
    if (a.recovery != b.recovery) a.recovery
    else if (a.tenant == b.tenant) a.seq < b.seq
    else if ((a.tenant > lastTenant) != (b.tenant > lastTenant)) a.tenant > lastTenant
    else a.tenant < b.tenant
  pure def canTerminate(draining: bool, ledger: int, actual: int): bool =
    draining and ledger == 0 and actual == 0
  pure def occupied(sfuAck: bool, turnDeleted: bool): { sfu: bool, turn: bool } =
    { sfu: not(sfuAck), turn: not(turnDeleted) }
}
