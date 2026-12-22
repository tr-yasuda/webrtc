module playback {
  // Route IDs stand for one subscription's bindings of both endpoint attempts
  // and unchanged permissions. Withdrawal ends this subscription.
  pure val none = -1
  pure val lastPath = 2
  type State = {
    selected: int, candidate: int, received: Set[int], outputFence: bool, selectedStopped: bool,
    rendering: Set[int], confirmed: int, pending: int, pendingCurrent: bool, muted: bool, autoplay: bool,
    lastPrepared: int, ended: bool
  }
  var s: State

  pure def silence(x: State): State = { ...x,
    rendering: Set(), confirmed: none, pendingCurrent: false,
  }

  action start(outputFence: bool): bool = s' = {
    selected: 0, candidate: none, received: Set(),
    outputFence: outputFence, selectedStopped: false,
    rendering: Set(), confirmed: none, pending: none, pendingCurrent: false, muted: false, autoplay: true,
    lastPrepared: 0, ended: false,
  }
  action init = {
    nondet outputFence = Set(false, true).oneOf()
    start(outputFence)
  }

  action prepare = all {
    not(s.ended), s.candidate == none, s.lastPrepared < lastPath,
    s' = { ...s, lastPrepared: s.lastPrepared + 1, candidate: s.lastPrepared + 1 },
  }

  def canReceive(path: int): bool = all {
    not(s.ended), not(s.muted),
    (path == s.selected and not(s.selectedStopped)) or (s.candidate != none and path == s.candidate),
  }
  action receive(path: int): bool = s' = if (canReceive(path))
    s.with("received", s.received.union(Set(path)))
    else s

  val canAdopt = all {
    not(s.ended), s.candidate != none, s.muted or s.received.contains(s.candidate),
    s.outputFence or s.selectedStopped,
  }
  action loseMedia(path: int): bool = s' = if (path == s.selected)
    silence(s.with("received", s.received.exclude(Set(path))))
    else s.with("received", s.received.exclude(Set(path)))

  // A stop observation represents an acknowledged stop or an authority-validated expiry.
  action observeStop(path: int): bool = s' = if (not(s.ended) and path == s.selected)
    silence({ ...s, selectedStopped: true, received: s.received.exclude(Set(path)) })
    else s

  action adopt(path: int): bool = s' = if (canAdopt and path == s.candidate)
    silence({ ...s, selected: path, candidate: none,
      received: s.received.intersect(Set(path)), selectedStopped: false })
    else s

  def canPresent(path: int): bool = all {
    path == s.selected, canReceive(path), s.received.contains(path), s.autoplay,
  }
  action present(path: int): bool = all {
    canPresent(path),
    s' = if (s.pending == none)
      { ...s, rendering: Set(path), pending: path, pendingCurrent: true }
      else s.with("rendering", Set(path)),
  }

  action confirm = s' = { ...s, pending: none, pendingCurrent: false,
    confirmed: if (s.pendingCurrent and s.pending == s.selected and s.rendering.contains(s.pending))
      s.pending else s.confirmed }

  action mute = s' = silence({ ...s, muted: true, received: Set() })
  action unmute = s' = s.with("muted", false)
  action blockAutoplay = all {
    s.received.contains(s.selected),
    s' = silence(s.with("autoplay", false)),
  }
  action retryPlayback = s' = s.with("autoplay", true)

  val status = if (s.ended) "ended"
    else if (s.muted) "muted"
    else if (not(s.received.contains(s.selected))) "waiting"
    else if (not(s.autoplay)) "autoplayBlocked"
    else if (s.confirmed != none) "playing"
    else "received"

  action expire(path: int): bool = s' = if (s.candidate != none and path == s.candidate)
    { ...s, candidate: none, received: s.received.exclude(Set(path)) }
    else s

  action end = s' = silence({ ...s, ended: true, candidate: none, received: Set() })

  action step = {
    nondet path = Set(0, 1, lastPath).oneOf()
    any {
      prepare, receive(path), adopt(path), observeStop(path), present(path), confirm,
      loseMedia(path), mute, unmute, blockAutoplay, retryPlayback, expire(path), end,
    }
  }

  invariant singleRoute = s.rendering.size() <= 1 and s.rendering.subseteq(Set(s.selected))
  invariant playbackAuthorized = all {
    s.received.forall(path => canReceive(path)), s.rendering.forall(path => canPresent(path)),
    s.confirmed == none or s.rendering.contains(s.confirmed),
    not(s.ended) or (s.candidate == none and s.received == Set() and s.rendering == Set()),
  }
}
