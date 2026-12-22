module bandwidth {
  pure val startKbps = 300
  pure val periodMs = 200
  pure def feedback(ccfb: bool, twcc: bool): str =
    if (ccfb) "ccfb" else if (twcc) "twcc" else "rr"
  pure def rr(kbps: int, lost: int, expected: int): int = {
    val estimate = if (expected <= 0) kbps
      else if (lost * 100 >= expected * 10) kbps * 7 / 10
      else if (lost * 100 <= expected * 2) kbps * 105 / 100 else kbps
    if (estimate < 32) 32 else if (estimate > 2000) 2000 else estimate
  }
  pure def available(kbps: int, cap: int, audio: int, controlAndRtx: int, breaker: bool): int = {
    val left = (if (kbps < cap) kbps else cap) * 85 / 100 - audio - controlAndRtx
    if (breaker or left < 0) 0 else left
  }
  type Layer = { rank: int, ceiling: int, observed: int }
  pure def chooseLayer(layers: Set[Layer], budget: int): int =
    layers.filter(l => l.ceiling <= budget and l.observed <= budget)
      .fold(0, (best, l) => if (l.rank > best) l.rank else best)
  pure def switchLayer(current: int, target: int, stableMs: int, keyframe: bool, emergency: bool): int =
    if (target == 0 or (emergency and not(keyframe))) 0
    else if (not(keyframe) or (target > current and stableMs < 2000)) current
    else target
  pure def inTime(audio: bool, ageMs: int): bool = ageMs <= (if (audio) 60 else 120)
}
