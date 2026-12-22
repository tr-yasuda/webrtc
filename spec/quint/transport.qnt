module transport {
  import deadlines.* from "./deadlines"
  type Connection = { ice: bool, dtls: bool, fingerprintMatches: bool,
    pcConnected: bool, latestAnswer: bool }
  pure def ready(c: Connection): bool =
    c.ice and c.dtls and c.fingerprintMatches and c.pcConnected and c.latestAnswer
  type Binding = { subscription: int, route: int, connection: int, negotiation: int, mid: int }
  type Stats = { frames: int, samples: int, concealed: int }
  pure def progressed(video: bool, prev: Stats, curr: Stats): bool =
    if (video) curr.frames > prev.frames
    else curr.samples - curr.concealed > prev.samples - prev.concealed
  pure def confirmed(current: Binding, report: Binding, sent: bool, lost: bool): bool =
    current == report and sent and not(lost)
  pure def canSwitch(required: Set[int], muted: Set[int], paused: Set[int],
      verified: Set[int]): bool = required.exclude(muted).exclude(paused).subseteq(verified)
  pure def canSend(c: Connection, intended: bool, bound: bool, permitted: bool,
      active: bool, trial: bool): bool =
    ready(c) and intended and bound and permitted and (active or trial)
  pure def adopt(c: Connection, binding: bool, authorized: bool, timelyEvidence: bool,
      replacingLive: bool, allReceived: bool): bool =
    ready(c) and binding and authorized and timelyEvidence and (not(replacingLive) or allReceived)
  pure def missingTrack(connected: bool, expected: bool, elapsed: int, video: bool): str =
    if (not(connected)) "recover"
    else if (not(expected) or elapsed < prepareMs) "wait"
    else if (elapsed >= 2 * prepareMs) "failSubscription"
    else if (video) "checkBindingAndRequestKeyframe" else "checkBinding"
}
