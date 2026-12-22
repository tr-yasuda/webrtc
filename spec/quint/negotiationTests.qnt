module negotiationTests {
  import negotiation.* from "./negotiation"
  pure val audio = { mid: 1, target: 3, publishing: true, active: true, codec: true,
    kind: "audio", direction: "sendonly" }
  pure val video = { mid: 2, target: 4, publishing: false, active: true, codec: false,
    kind: "video", direction: "recvonly" }
  pure val allowed = Set((true,3,"audio"),(false,4,"video"),(true,5,"audio"))
  pure def ok(sections: Set[Section]): bool = preflight(sections, Set(audio), allowed, true, true, true)
  run bindingTest = assert(all {
    ok(Set(audio, video)), answer(audio) == "recvonly", answer(video) == "rejectSection",
    answer(video.with("codec", true)) == "sendonly",
    not(ok(Set(audio.with("codec", false)))), not(ok(Set(audio.with("target", 5)))),
    not(ok(Set(audio, audio.with("mid", 2)))), not(ok(Set(audio, video.with("mid", 1)))),
    not(ok(Set(audio, video.with("target", 6)))), not(ok(Set(video))),
    not(ok(Set(audio, video.with("kind", "application")))),
  })
  run stopSectionTest = {
    val stopped = { ...audio, active: false, target: -1 }
    assert(all {
      ok(Set(stopped)),
      not(ok(Set(stopped.with("kind", "video")))),
      not(ok(Set(stopped.with("target", audio.target)))),
    })
  }
  run serializeTest = assert(all {
    not(offerDue({ snapshot: true, stable: true, pending: true, dirty: true })),
    offerDue({ snapshot: true, stable: true, pending: false, dirty: true }),
    afterFailure(false, false) == "lookup", afterFailure(true, false) == "rollback",
    afterFailure(false, true) == "discardAndRecover",
  })
}
