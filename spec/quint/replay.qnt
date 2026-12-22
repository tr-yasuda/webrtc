module replay {
  // One delayed message may be delivered repeatedly, including after rejoining.
  pure val limit = 5
  pure val kinds = Set("subscribe", "cancel", "send", "ready", "disconnect", "leave")
  type Snapshot = { rev: int, joined: bool, online: bool, sub: bool, preparing: bool, switched: bool }
  type Message = { kind: str, rev: int }
  var s: Snapshot
  var msg: Message
  var violation: bool

  action init = all {
    s' = { rev: 0, joined: true, online: true, sub: false, preparing: false, switched: false },
    msg' = { kind: "none", rev: -1 },
    violation' = false,
  }

  pure def enabledFor(x: Snapshot, k: str): bool = all {
    x.joined,
    any {
      k == "subscribe" and not(x.sub),
      k == "cancel" and x.sub,
      k == "send" and x.sub and x.online,
      k == "ready" and x.preparing,
      k == "disconnect" and x.online,
      k == "leave",
    }
  }

  action queue(k: str): bool = all {
    enabledFor(s, k), msg' = { kind: k, rev: s.rev }, s' = s, violation' = violation,
  }

  pure def applyEvent(x: Snapshot, k: str): Snapshot =
    if (k == "send") x
    else { ...x, rev: x.rev + 1,
      joined: k != "leave",
      online: x.online and k != "leave" and k != "disconnect",
      sub: k == "subscribe" or (x.sub and k != "cancel" and k != "leave"),
      preparing: false,
      switched: if (k == "ready") not(x.switched) else x.switched,
    }

  val accepted = msg.rev == s.rev and enabledFor(s, msg.kind)
  action deliver = all {
    msg.kind != "none", s.rev < limit or not(accepted) or msg.kind == "send",
    s' = if (accepted) applyEvent(s, msg.kind) else s, msg' = msg,
    violation' = (violation or (accepted and msg.rev != s.rev)),
  }
  action local(k: str): bool = all {
    s.rev < limit, enabledFor(s, k), s' = applyEvent(s, k), msg' = msg, violation' = violation,
  }
  action beginMove = all {
    s.rev < limit, s.joined, s.online, s.sub, not(s.preparing),
    s' = { ...s, rev: s.rev + 1, preparing: true }, msg' = msg, violation' = violation,
  }
  action abortMove = all {
    s.rev < limit, s.preparing,
    s' = { ...s, rev: s.rev + 1, preparing: false }, msg' = msg, violation' = violation,
  }
  action rejoin = all {
    s.rev < limit, not(s.joined),
    s' = { ...s, rev: s.rev + 1, joined: true, online: true }, msg' = msg, violation' = violation,
  }
  action reconnect = all {
    s.rev < limit, s.joined, not(s.online),
    s' = { ...s, rev: s.rev + 1, online: true }, msg' = msg, violation' = violation,
  }
  // At the finite revision horizon, stale deliveries can still be observed.
  action horizon = all { s.rev == limit, s' = s, msg' = msg, violation' = violation }
  action step = {
    nondet k = kinds.oneOf()
    any {
      queue(k), deliver, local(k), beginMove, abortMove, rejoin, reconnect, horizon
    }
  }
  invariant freshness = not(violation) and (not(s.sub) or s.joined)
    and (not(s.preparing) or (s.sub and s.online)) and (not(s.online) or s.joined)
}
