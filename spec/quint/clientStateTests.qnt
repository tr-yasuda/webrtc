module clientStateTests {
  import clientState.* from "./clientState"
  pure val room = { ended: false, leaving: false, needsLogin: false, mediaLost: false, reauthorizing: false }
  pure val live = { removed: false, failed: false, stopping: false, muted: false, paused: false,
    recovering: false, capacity: false, active: true, allowed: true, flowing: true, received: true }
  run roomTest = assert(all {
    status(room) == "joined", status(room.with("mediaLost", true)) == "recovering",
    status({ ...room, mediaLost: true, ended: true }) == "ended",
    status(room.with("needsLogin", true)) == "reauthRequired",
    status({ ...room, leaving: true, mediaLost: true }) == "leaving",
    status({ ...room, leaving: true, ended: true }) == "ended",
    notify(Set(1), Set(2), Set(), false) == Set(2), notify(Set(1,2), Set(), Set(2), true) == Set(1),
  })
  run rosterTest = assert(all {
    acceptRoster(1, 2, true, false), not(acceptRoster(2, 2, true, false)),
    not(acceptRoster(2, 1, true, false)), not(acceptRoster(1, 2, false, false)),
    not(acceptRoster(1, 2, true, true)),
  })
  run trackTest = assert(all {
    track(live, true) == "sending", track(live, false) == "receiving",
    track(live.with("received", false), false) == "waiting.connecting",
    track(live.with("allowed", false), true) == "waiting.connecting",
    track(live.with("active", false), false) == "waiting.connecting",
    track(live.with("paused", true), false) == "paused.bandwidth",
    track(live.with("capacity", true), true) == "waiting.capacity",
    track(live.with("muted", true), true) == "muted",
    track(live.with("stopping", true), false) == "ending",
    track(live.with("removed", true), false) == "absent",
  })
}
