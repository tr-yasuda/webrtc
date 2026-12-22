module ownershipTests {
  import ownership.* from "./ownership"

  action kept(i: int): bool = all {
    assert(slot.holder == i and slot.remaining > 0 and not(matches) and not(slot.lostLiveOwner)), slot' = slot
  }
  run otherCustomerTest = init.then(acquire(1)).then(requestRelease).then(confirmRelease).then(sweep)
    .then(acquire(2)).then(deliverRelease).then(deliverRelease).then(kept(2))
  run sameCustomerTest = init.then(acquire(1)).then(requestRelease).then(confirmRelease).then(sweep)
    .then(acquire(1)).then(deliverRelease).then(kept(1))
  run oldControllerTest = init.then(acquire(1)).then(requestRelease).then(crash)
    .then(takeOver).then(deliverRelease)
    .then(all { assert(not(matches) and slot.holder == 1), slot' = slot })
    .then(confirmRelease).then(sweep).then(acquire(2)).then(deliverRelease).then(kept(2))
  run orphanTest = init.then(acquire(1)).then(crash).then(tick).then(tick)
    .then(takeOver).then(confirmRelease).then(sweep).then(acquire(2)).then(kept(2))

  run expiredWithoutReceiptTest = init.then(acquire(1)).then(tick).then(tick)
    .then(all { assert(not(canSweep) and slot.holder == 1), slot' = slot })
    .then(confirmRelease).then(sweep).then(acquire(2)).then(kept(2))
}
