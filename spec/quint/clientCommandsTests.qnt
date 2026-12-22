module clientCommandsTests {
  import clientCommands.* from "./clientCommands"
  import deadlines.* from "./deadlines"
  pure val h = { member: 3, joining: false, leaving: false, ended: false }
  pure val p = { sameRoom: true, authorized: true, self: false, exists: true, current: 5 }
  run coalesceTest = assert(all {
    join(h, false, false) == "reuse", join({ ...h, member: -1, joining: true }, false, false) == "share",
    join(h, true, false) == "ABORTED", join(h.with("member", -1), false, true) == "REAUTH_REQUIRED",
    subscribe(h, p) == "reuse", subscribe(h, p.with("current", -1)) == "create",
    subscribe(h, p.with("self", true)) == "SELF_SUBSCRIBE",
    subscribe(h, p.with("authorized", false)) == "FORBIDDEN",
    subscribe(h.with("ended", true), p) == "CLOSED",
    unsubscribe(4, 5, Set(4)) == "ended", unsubscribe(5, 5, Set(4)) == "stop",
  })
  run inputTest = assert(all {
    source("audio", "", true) == "microphone", source("video", "", true) == "camera",
    source("video", "screen", true) == "screen", source("audio", "screen", true) == "INVALID_TRACK",
    source("audio", "", false) == "INVALID_TRACK",
  })
  run stopTest = assert(all {
    stopResult(false, false, false) == "stopLocal",
    stopResult(true, true, stopProven(5000, 2900, true, false, false, false)) == "pending",
    stopResult(true, false, stopProven(5000, 2900, true, true, false, false)) == "pending",
    stopResult(true, true, stopProven(5000, 2900, true, true, false, false)) == "resolve",
  })
}
