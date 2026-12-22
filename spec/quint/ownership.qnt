module ownership {
  // One reusable slot, two customers and a replacement Room controller.
  // The lease record survives a controller crash. Only its current term can write.
  pure val members = Set(1, 2)
  pure val free = 0
  type Slot = {
    term: int, online: bool, holder: int, generation: int, remaining: int, confirmed: bool,
    delayedTerm: int, delayedGeneration: int, lostLiveOwner: bool
  }
  var slot: Slot
  action init = slot' = {
    term: 1, online: true, holder: free, generation: 0, remaining: 0, confirmed: false,
    delayedTerm: 0, delayedGeneration: 0, lostLiveOwner: false
  }
  action acquire(i: int): bool = all {
    slot.online, slot.holder == free, slot.generation < 3,
    slot' = { ...slot, holder: i, generation: slot.generation + 1, remaining: 2, confirmed: false }
  }
  action crash = all {
    slot.online, slot.term == 1, slot' = slot.with("online", false)
  }
  action takeOver = all {
    not(slot.online), slot' = { ...slot, online: true, term: slot.term + 1 }
  }
  action requestRelease = all {
    slot.online, slot.holder != free, slot.remaining > 0,
    slot' = { ...slot, delayedTerm: slot.term, delayedGeneration: slot.generation, remaining: 0 }
  }
  val matches = all {
    slot.online, slot.delayedTerm == slot.term, slot.delayedGeneration == slot.generation
  }
  action confirmRelease = all {
    slot.online, slot.holder != free, slot.remaining == 0, not(slot.confirmed),
    slot' = slot.with("confirmed", true)
  }
  action deliverRelease = all {
    slot.delayedTerm > 0,
    slot' = if (matches and slot.confirmed)
      { ...slot, holder: free, lostLiveOwner: slot.remaining > 0, remaining: 0 }
      else slot
  }
  // No renewal arrives in this scenario. Expiry fences forwarding even during downtime.
  action tick = all {
    slot.remaining > 0, slot' = slot.with("remaining", slot.remaining - 1)
  }
  val canSweep = slot.online and slot.holder != free and slot.remaining == 0 and slot.confirmed
  action sweep = all {
    canSweep, slot' = slot.with("holder", free)
  }
  action step = any {
    { nondet i = members.oneOf() acquire(i) },
    crash, takeOver, requestRelease, deliverRelease, tick, confirmRelease, sweep,
    all { slot.holder == free, slot' = slot }
  }
  invariant retained = not(slot.lostLiveOwner) and (slot.remaining == 0 or members.contains(slot.holder))
  invariant noEarlyReuse = slot.holder != free or slot.generation == 0 or slot.confirmed
  temporal released = (weakFair(takeOver, slot) and weakFair(tick, slot) and weakFair(confirmRelease, slot) and weakFair(sweep, slot))
    .implies(eventually(always(slot.holder == free)))
}
