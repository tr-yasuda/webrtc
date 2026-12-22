module clientCommands {
  type Handle = { member: int, joining: bool, leaving: bool, ended: bool }
  pure def join(h: Handle, canceled: bool, needsLogin: bool): str =
    if (canceled) "ABORTED"
    else if (h.leaving and not(h.ended)) "waitForExit"
    else if (h.member >= 0 and not(h.ended)) "reuse"
    else if (h.joining) "share"
    else if (needsLogin) "REAUTH_REQUIRED" else "request"
  pure def source(kind: str, requested: str, live: bool): str =
    if (not(live)) "INVALID_TRACK"
    else if (kind == "audio" and requested == "") "microphone"
    else if (kind == "video" and Set("", "camera", "screen").contains(requested))
      (if (requested == "") "camera" else requested)
    else "INVALID_TRACK"
  type Subject = { sameRoom: bool, authorized: bool, self: bool, exists: bool, current: int }
  pure def subscribe(h: Handle, p: Subject): str =
    if (h.ended or h.leaving) "CLOSED"
    else if (not(p.sameRoom and p.exists)) "NOT_FOUND"
    else if (not(p.authorized)) "FORBIDDEN"
    else if (p.self) "SELF_SUBSCRIBE"
    else if (p.current >= 0) "reuse" else "create"
  pure def unsubscribe(id: int, current: int, ownedEnded: Set[int]): str =
    if (ownedEnded.contains(id)) "ended"
    else if (id >= 0 and id == current) "stop" else "NOT_FOUND"
  pure def stopResult(localStopped: bool, committed: bool, fenced: bool): str =
    if (not(localStopped)) "stopLocal"
    else if (not(committed and fenced)) "pending" else "resolve"
}
