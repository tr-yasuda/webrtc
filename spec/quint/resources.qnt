module resources {
  import state.* from "./state"

  pure def demand(x: Membership): Set[int] =
    if (x.published) x.subs.union(Set(sender)) else Set()

  pure def onNode(y: Placement, n: int): Set[int] = if (n == 1) y.a else y.b
  pure def without(y: Placement, ids: Set[int]): Placement =
    { ...y, a: y.a.exclude(ids), b: y.b.exclude(ids) }

  pure def place(y: Placement, i: int, n: int): Placement = {
    val cleared = without(y, Set(i))
    if (n == 1) cleared.with("a", cleared.a.union(Set(i)))
    else cleared.with("b", cleared.b.union(Set(i)))
  }

  val attached = h.a.union(h.b)
  val moving = m.pending != Set()
  def incoming(n: int): Set[int] = m.pending.exclude(onNode(h, n))
  def retiring(n: int): Set[int] = if (n == 1) h.oldA else h.oldB
  // Only distinct, ownership-checked release receipts count here (see ownership).
  def awaitingRelease(n: int): int = if (n == 1) h.pendingA else h.pendingB
  pure def retire(y: Placement, moves: Move, ids: Set[int]): Placement = {
    ...y,
    pendingA: y.pendingA + moves.pending.exclude(y.a).intersect(ids).size(),
    pendingB: y.pendingB + moves.pending.exclude(y.b).intersect(ids).size(),
  }
  def load(n: int): int =
    onNode(h, n).size() + incoming(n).size() + retiring(n).size() + awaitingRelease(n)
  def cancel(ids: Set[int]): Move = {
    pending: m.pending.exclude(ids),
    connected: m.connected.exclude(ids),
    fromSource: if (ids.contains(sender)) Set() else m.fromSource,
    atViewer: m.atViewer.exclude(ids),
  }
  def confirmed(i: int): Set[int] =
    if (i == sender) m.fromSource else m.atViewer.intersect(Set(i))
  def accepting(n: int): bool = not(h.down.contains(n) or h.draining.contains(n))
  val active = if (p.muted or not(attached.contains(sender))) Set() else p.subs.intersect(attached)
  def affected(i: int): Set[int] = if (i == sender) active else active.intersect(Set(i))

  def crossNode(n: int): Set[int] =
    if (onNode(h, n).contains(sender)) Set() else active.intersect(onNode(h, n))
  val relays = nodes.filter(n => crossNode(n) != Set())
}
