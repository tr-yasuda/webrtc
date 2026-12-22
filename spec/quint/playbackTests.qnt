module playbackTests {
  import playback.* from "./playback"
  action checkState(ok: bool): bool = all { assert(ok), s' = s }

  run preparedMediaStaysSilentTest = start(true).then(receive(0)).then(present(0)).then(confirm)
    .then(prepare).then(receive(1))
    .then(checkState(s.rendering == Set(0) and s.confirmed == 0 and not(canPresent(1))))
    .then(checkState(not(s.selectedStopped) and canAdopt))
    .then(present(0)).then(adopt(1))
    .then(checkState(s.selected == 1 and s.rendering == Set() and s.confirmed == none))
    .then(confirm).then(checkState(s.confirmed == none))
    .then(present(1)).then(checkState(status == "received")).then(confirm)
    .then(checkState(s.rendering == Set(1) and s.confirmed == 1))

  run cannotSkipStopWithoutOutputFenceTest = start(false).then(receive(0)).then(present(0)).then(confirm)
    .then(prepare).then(receive(1)).then(loseMedia(0))
    .then(checkState(status == "waiting" and not(s.selectedStopped)))
    .then(adopt(1)).then(checkState(s.selected == 0 and not(canAdopt)))
    .then(observeStop(1)).then(checkState(not(canAdopt)))
    .then(observeStop(0)).then(adopt(1)).then(present(1)).then(confirm)
    .then(observeStop(0)).then(checkState(s.rendering == Set(1) and s.confirmed == 1))

  run mutedSourceCanMoveWithoutMediaTest = start(true).then(receive(0)).then(present(0))
    .then(mute).then(confirm)
    .then(checkState(status == "muted" and s.rendering == Set() and s.confirmed == none))
    .then(prepare).then(adopt(1)).then(confirm)
    .then(checkState(status == "muted" and s.selected == 1 and s.received == Set()))
    .then(unmute).then(checkState(status == "waiting" and not(canPresent(1))))
    .then(receive(1)).then(present(1)).then(confirm).then(checkState(status == "playing"))

  run autoplayBlockedAfterReceivingTest = start(true).then(receive(0)).then(present(0))
    .then(blockAutoplay)
    .then(checkState(status == "autoplayBlocked" and s.received == Set(0) and not(canPresent(0))))
    .then(retryPlayback).then(present(0)).then(confirm).then(checkState(status == "received"))
    .then(present(0)).then(confirm).then(checkState(status == "playing"))

  run unmuteRequiresNewReceptionBeforeAdoptionTest = start(true).then(prepare).then(receive(1))
    .then(mute).then(receive(1)).then(unmute).then(adopt(1))
    .then(checkState(s.selected == 0 and not(canAdopt)))
    .then(receive(1)).then(adopt(1)).then(checkState(s.selected == 1 and status == "received"))

  run expiredCandidateCannotLendReadinessTest = start(true).then(prepare).then(receive(1))
    .then(expire(1)).then(prepare).then(receive(1))
    .then(checkState(s.candidate == 2 and not(canAdopt) and not(canPresent(1))))
    .then(receive(2)).then(expire(1)).then(adopt(1))
    .then(checkState(s.selected == 0 and s.candidate == 2)).then(adopt(2))
    .then(present(2)).then(confirm).then(checkState(status == "playing" and s.confirmed == 2))

  run endStopsPlaybackEvenWithLateEventsTest = start(true).then(receive(0)).then(present(0))
    .then(prepare).then(receive(1)).then(end)
    .then(receive(0)).then(receive(1)).then(adopt(1)).then(confirm)
    .then(checkState(status == "ended" and s.received == Set() and s.rendering == Set()
      and not(canAdopt) and not(canPresent(0)) and not(canPresent(1))))

  run lostCandidateTest = start(true).then(receive(0)).then(present(0)).then(confirm)
    .then(prepare).then(receive(1)).then(loseMedia(1)).then(adopt(1))
    .then(checkState(not(canAdopt) and s.rendering == Set(0)))
    .then(receive(1)).then(adopt(1)).then(checkState(s.selected == 1))
}
