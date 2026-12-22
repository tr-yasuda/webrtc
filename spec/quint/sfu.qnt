module sfu {
  import state.* from "./state"
  import resources.* from "./resources"
  import pubsub.* from "./pubsub"
  import placement.* from "./placement"
  import migration.* from "./migration"

  action step = {
    nondet i = members.oneOf()
    nondet n = nodes.oneOf()
    nondet v = viewers.oneOf()
    any {
      createRoom, join(i), leave(i), publish, unpublish, subscribe(i), unsubscribe(i),
      toggleMute, attach(i, n), drain(n), prepare(i, n), connect(i), receive(i, v),
      cutover(i), reclaim(i), resume(n), timeout(i), releaseConfirmed(n), lose(n), stop(n), restart(n)
    }
  }

  invariant noLoopback = not(p.subs.contains(sender))
  invariant membership = all {
    p.room or p.joined == Set(),
    not(p.published) or p.joined.contains(sender),
    p.published or (p.subs == Set() and not(p.muted)),
    p.subs.subseteq(p.joined.intersect(viewers)),
  }
  invariant allocation = all {
    h.a.intersect(h.b) == Set(), attached.subseteq(demand(p)),
    h.down.intersect(h.draining) == Set(),
    nodes.forall(n => load(n) <= capacity(n) and (not(h.down.contains(n)) or load(n) == 0)),
    m.pending.subseteq(attached), m.connected.subseteq(m.pending),
    nodes.forall(n => incoming(n) == Set() or accepting(n)),
    h.oldA.intersect(h.oldB) == Set(),
    h.oldA.union(h.oldB).intersect(m.pending) == Set(),
    m.atViewer.subseteq(active.intersect(m.connected)),
    m.fromSource.subseteq(active), m.connected.contains(sender) or m.fromSource == Set(),
  }
  invariant handover = not(h.premature)
  invariant sharing = all {
    relays.size() <= 1,
    active.forall(i => nodes.exists(n => onNode(h, n).contains(i)
      and (onNode(h, n).contains(sender) or relays.contains(n)))),
    relays.forall(n => p.subs.intersect(onNode(h, n)) != Set()),
  }
}
