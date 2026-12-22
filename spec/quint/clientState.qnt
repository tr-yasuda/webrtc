module clientState {
  type RoomView = { ended: bool, leaving: bool, needsLogin: bool, mediaLost: bool, reauthorizing: bool }
  pure def status(r: RoomView): str =
    if (r.ended) "ended" else if (r.leaving) "leaving"
    else if (r.needsLogin) "reauthRequired"
    else if (r.mediaLost or r.reauthorizing) "recovering" else "joined"
  type TrackView = { removed: bool, failed: bool, stopping: bool, muted: bool, paused: bool,
    recovering: bool, capacity: bool, active: bool, allowed: bool, flowing: bool, received: bool }
  pure def track(t: TrackView, publishing: bool): str =
    if (t.removed) "absent" else if (t.failed) "failed" else if (t.stopping) "ending"
    else if (t.muted) "muted" else if (t.recovering) "recovering"
    else if (t.capacity) "waiting.capacity"
    else if (not(t.active and t.allowed)) "waiting.connecting"
    else if (not(publishing) and t.paused) "paused.bandwidth"
    else if (not(t.flowing)) "waiting.connecting"
    else if (publishing) "sending" else if (t.received) "receiving" else "waiting.connecting"
  pure def acceptRoster(currentRevision: int, revision: int, currentSocket: bool, leaving: bool): bool =
    currentSocket and not(leaving) and revision > currentRevision

  pure def notify(watchers: Set[int], registering: Set[int], stopped: Set[int],
      changed: bool): Set[int] =
    (if (changed) watchers.union(registering) else registering).exclude(stopped)
}
