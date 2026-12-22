module state {
  pure val sender = 0
  pure val viewers = Set(1, 2)
  pure val members = viewers.union(Set(sender))
  pure val nodes = Set(1, 2)
  pure def capacity(n: int): int = if (n == 1) 3 else 2

  type Membership = { room: bool, joined: Set[int], published: bool, subs: Set[int], muted: bool }
  type Placement = { a: Set[int], b: Set[int], draining: Set[int], down: Set[int], oldA: Set[int], oldB: Set[int], pendingA: int, pendingB: int, premature: bool }
  type Move = {
    pending: Set[int], connected: Set[int], fromSource: Set[int], atViewer: Set[int]
  }
  pure val idle = { pending: Set(), connected: Set(), fromSource: Set(), atViewer: Set() }

  var p: Membership
  var h: Placement
  var m: Move

  action init = all {
    p' = { room: false, joined: Set(), published: false, subs: Set(), muted: false },
    h' = { a: Set(), b: Set(), draining: Set(), down: Set(), oldA: Set(), oldB: Set(), pendingA: 0, pendingB: 0, premature: false },
    m' = idle,
  }
}
