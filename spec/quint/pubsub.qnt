module pubsub {
  import state.* from "./state"
  import resources.* from "./resources"

  action change(intent: Membership): bool = {
    val removed = demand(p).exclude(demand(intent))
    val keep = if (intent.muted) Set() else intent.subs
    all {
      p' = intent, h' = { ...without(h, removed),
        pendingA: retire(h, m, removed).pendingA + h.a.intersect(removed).size(),
        pendingB: retire(h, m, removed).pendingB + h.b.intersect(removed).size(),
      },
      m' = { ...cancel(removed),
        fromSource: m.fromSource.intersect(keep),
        atViewer: m.atViewer.intersect(keep)
      }
    }
  }

  action createRoom = all { not(p.room), change(p.with("room", true)) }
  action join(i: int): bool = all {
    p.room, not(p.joined.contains(i)),
    change(p.with("joined", p.joined.union(Set(i))))
  }
  action unpublish = all {
    p.published, change({ ...p, published: false, subs: Set(), muted: false })
  }
  action leave(i: int): bool = all {
    p.joined.contains(i),
    change({ ...p,
      joined: p.joined.exclude(Set(i)),
      published: p.published and i != sender,
      muted: p.muted and i != sender,
      subs: if (i == sender) Set() else p.subs.exclude(Set(i))
    })
  }
  action publish = all {
    p.joined.contains(sender), not(p.published), change(p.with("published", true))
  }
  action subscribe(i: int): bool = all {
    p.published, i != sender, p.joined.contains(i), not(p.subs.contains(i)),
    change(p.with("subs", p.subs.union(Set(i))))
  }
  action unsubscribe(i: int): bool = all {
    p.subs.contains(i), change(p.with("subs", p.subs.exclude(Set(i))))
  }
  action toggleMute = all { p.published, change(p.with("muted", not(p.muted))) }
}
