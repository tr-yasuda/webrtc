module placement {
  import state.* from "./state"
  import resources.* from "./resources"

  action attach(i: int, n: int): bool = all {
    demand(p).contains(i), not(attached.contains(i)), accepting(n), load(n) < capacity(n),
    h' = place(h, i, n), p' = p, m' = m,
  }
  action drain(n: int): bool = {
    val canceled = m.pending.exclude(onNode(h, n))
    all {
      accepting(n),
      h' = retire(h, m, canceled).with("draining", h.draining.union(Set(n))),
      p' = p, m' = cancel(canceled),
    }
  }

  // This model has only planned moves. A recovery is modeled in reconnect.
  action resume(n: int): bool = {
    val canceled = m.pending.intersect(onNode(h, n))
    all {
      h.draining.contains(n),
      h' = retire(h, m, canceled).with("draining", h.draining.exclude(Set(n))),
      p' = p, m' = cancel(canceled),
    }
  }
  action releaseConfirmed(n: int): bool = all {
    awaitingRelease(n) > 0,
    h' = if (n == 1) h.with("pendingA", h.pendingA - 1)
         else h.with("pendingB", h.pendingB - 1),
    p' = p, m' = m,
  }
  // The failed boot has been isolated. Canceled candidates on surviving nodes still count.
  action lose(n: int): bool = all {
    not(h.down.contains(n)),
    h' = { ...without(h, onNode(h, n)),
      pendingA: if (n == 1) 0 else retire(h, m, m.pending).pendingA,
      pendingB: if (n == 2) 0 else retire(h, m, m.pending).pendingB,
      oldA: if (n == 1) Set() else h.oldA,
      oldB: if (n == 2) Set() else h.oldB,
      down: h.down.union(Set(n)), draining: h.draining.exclude(Set(n)) },
    p' = p, m' = idle,
  }
  action stop(n: int): bool = all { h.draining.contains(n), load(n) == 0, lose(n) }
  action restart(n: int): bool = all {
    h.down.contains(n), h' = h.with("down", h.down.exclude(Set(n))), p' = p, m' = m
  }
}
