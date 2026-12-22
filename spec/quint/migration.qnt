module migration {
  import state.* from "./state"
  import resources.* from "./resources"

  def canPrepare(i: int, n: int): bool = all {
    attached.contains(i), not(onNode(h, n).contains(i)),
    not(m.pending.contains(i)), not(h.oldA.union(h.oldB).contains(i)),
    accepting(n), load(n) < capacity(n),
  }

  // Admission and reservation share a linearization point. An earlier capacity
  // observation cannot authorize another reservation of the same last slot.
  action prepare(i: int, n: int): bool = all {
    canPrepare(i, n), p' = p, h' = h,
    m' = m.with("pending", m.pending.union(Set(i))),
  }
  action connect(i: int): bool = all {
    m.pending.contains(i), not(m.connected.contains(i)),
    m' = m.with("connected", m.connected.union(Set(i))), h' = h, p' = p,
  }
  action receive(i: int, viewer: int): bool = all {
    m.connected.contains(i), affected(i).contains(viewer), not(confirmed(i).contains(viewer)),
    m' = if (i == sender) m.with("fromSource", m.fromSource.union(Set(viewer)))
         else m.with("atViewer", m.atViewer.union(Set(viewer))),
    h' = h, p' = p,
  }

  def ready(i: int): bool =
    m.connected.contains(i) and affected(i).subseteq(confirmed(i))

  action cutover(i: int): bool = all {
    ready(i),
    h' = { ...place(h, i, if (h.a.contains(i)) 2 else 1),
      oldA: h.oldA.union(h.a.intersect(Set(i))),
      oldB: h.oldB.union(h.b.intersect(Set(i))),
      premature: not(m.connected.contains(i)) or active.exists(v =>
        (i == sender or i == v) and not(confirmed(i).contains(v)))
    },
    p' = p,
    // A receipt attests to a pair of endpoints. Switching either invalidates it.
    m' = { ...cancel(Set(i)),
      fromSource: if (i == sender) Set() else m.fromSource.exclude(Set(i)),
      atViewer: if (i == sender) Set() else m.atViewer.exclude(Set(i))
    },
  }
  action reclaim(i: int): bool = all {
    h.oldA.union(h.oldB).contains(i),
    h' = { ...h, oldA: h.oldA.exclude(Set(i)), oldB: h.oldB.exclude(Set(i)) },
    p' = p, m' = m,
  }
  action timeout(i: int): bool = all {
    m.pending.contains(i), m' = cancel(Set(i)), p' = p, h' = retire(h, m, Set(i)),
  }
}
