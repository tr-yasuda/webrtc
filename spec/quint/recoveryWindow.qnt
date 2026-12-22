module recoveryWindow {
  import deadlines.* from "./deadlines"
  pure val signal = 1
  pure val media = 2
  pure val auth = 3
  type Window = { now: int, missing: Set[int], until: int, candidate: int, ended: bool }
  var w: Window
  action init = w' = { now: 0, missing: Set(), until: 0, candidate: 0, ended: false }
  action lose(part: int): bool = all {
    not(w.ended), not(w.missing.contains(part)),
    w' = { ...w, missing: w.missing.union(Set(part)),
      until: if (w.missing == Set()) graceEnd(w.now) else w.until,
      candidate: if (part == auth) 0 else w.candidate },
  }
  def restored(part: int): Window = {
    val left = w.missing.exclude(Set(part))
    { ...w, missing: left, until: if (left == Set()) 0 else w.until,
      candidate: if (part == media) 0 else w.candidate }
  }
  action restoreControl(part: int): bool = all {
    not(w.ended), part != media, w.missing.contains(part), w' = restored(part)
  }
  action dropDemand = all {
    not(w.ended), w.missing.contains(media), w' = restored(media)
  }
  action prepare(exp: int): bool = all {
    not(w.ended), w.missing == Set(media), w.candidate == 0,
    safeBefore(w.now, prepareEnd(w.now, exp, w.until), true),
    w' = w.with("candidate", prepareEnd(w.now, exp, w.until)),
  }
  val canApply = w.missing == Set(media) and not(w.ended) and safeBefore(w.now, w.candidate, true)
  action applyCandidate = all { canApply, w' = restored(media) }
  action advance(t: int): bool = all {
    not(w.ended), t > w.now,
    w' = { ...w, now: t, ended: w.until > 0 and t >= w.until,
      candidate: if (t >= w.candidate) 0 else w.candidate }
  }
  action step = {
    nondet part = Set(signal, media, auth).oneOf()
    nondet t = Set(1000, 14899, 14900, 15000, 59999, 60000, 61000, 120000).oneOf()
    any { lose(part), restoreControl(part), dropDemand, prepare(120000),
      applyCandidate, advance(t), w' = w }
  }
  invariant deadline = all {
    (w.until == 0) == (w.missing == Set()),
    w.candidate == 0 or (w.missing.contains(media) and w.candidate <= w.until),
    not(w.ended) or (w.now >= w.until and w.candidate == 0 and not(canApply)),
  }
}
