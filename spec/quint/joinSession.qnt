module joinSession {
  // 認証済みの同一要求を二つの WSS が扱う。公開前なので停止を待つ送出はない。
  type State = { members: int, canceled: bool, owner: int, ended: bool, offline: bool }
  var ledger: State
  var event: str
  action init = all {
    ledger' = { members: 0, canceled: false, owner: 0, ended: false, offline: false },
    event' = "start",
  }
  action join = all {
    event' = "join",
    ledger' = if (ledger.canceled or ledger.members > 0) ledger
      else { ...ledger, members: ledger.members + 1, owner: 1 },
  }
  action cancel = all {
    event' = "cancel",
    ledger' = if (ledger.members == 0) ledger.with("canceled", true)
      else if (ledger.ended) ledger else ledger.with("owner", 2),
  }
  action retry = all {
    ledger.owner == 1, event' = "retry", ledger' = { ...ledger, owner: 2, offline: false },
  }
  action oldClose = all {
    ledger.owner > 0, event' = "oldClose",
    ledger' = if (ledger.owner == 1) ledger.with("offline", true) else ledger,
  }
  action leave = all {
    ledger.owner > 0, (not(ledger.offline) or ledger.owner == 2), event' = "leave",
    ledger' = { ...ledger, owner: 0, ended: true, offline: false },
  }
  action oldLeave = all {
    ledger.owner == 2, event' = "oldLeave", ledger' = ledger,
  }
  action expire = all {
    ledger.offline, event' = "expire",
    ledger' = { ...ledger, owner: 0, ended: true, offline: false },
  }
  action step = any { join, cancel, retry, oldClose, oldLeave, leave, expire }
  invariant uniqueMember = ledger.members <= 1 and (not(ledger.canceled) or ledger.members == 0)
  invariant liveOwner = (ledger.owner > 0) == (ledger.members == 1 and not(ledger.ended)) and (not(ledger.offline) or ledger.owner > 0)
  temporal canExit = (weakFair(leave, ledger) and weakFair(retry, ledger)).implies(eventually(always(ledger.owner == 0)))
}
