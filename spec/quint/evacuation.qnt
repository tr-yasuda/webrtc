module evacuation {
  import state.* from "./state"
  import resources.* from "./resources"
  import placement.* from "./placement"
  import migration.* from "./migration"

  // The retiring node has at most two connections. Node 1 has room for all three.
  action start = {
    nondet source = members.powerset().oneOf()
    nondet silent = Set(true, false).oneOf()
    all {
      source.size() <= capacity(2),
      p' = { room: true, joined: members, published: true, subs: viewers, muted: silent },
      h' = { a: members.exclude(source), b: source, down: Set(), draining: Set(2),
             oldA: Set(), oldB: Set(), pendingA: 0, pendingB: 0, premature: false },
      m' = idle,
    }
  }

  action step = {
    nondet i = members.oneOf()
    any {
      prepare(i, 1), connect(i), receive(i, 1), receive(i, 2), cutover(i), reclaim(i), stop(2),
      all { h.down.contains(2), p' = p, h' = h, m' = m }
    }
  }

  invariant continuity = all {
    attached == members, p.subs == viewers, not(h.premature),
    p.muted or active == viewers,
    not(h.down.contains(2)) or (h.a == members and load(2) == 0)
  }
  temporal completes = weakFair(step, (p, h, m)).implies(eventually(h.down.contains(2)))
}
