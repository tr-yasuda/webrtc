import Sfu.Revision

namespace Sfu

variable {cap : Nat → Nat}

structure Packet where
  revision : Nat
  track : Publication
  viewer : Member
  source : Slot
  destination : Slot

def Eligible (s : Snapshot) (frame : Packet) : Prop :=
  frame.revision = s.revision ∧
  Route s.intent s.hosts frame.track frame.viewer frame.source frame.destination

theorem queued_packet_invalidated {s u frame} (queued : Eligible s frame) (path : After cap s u) :
    ¬Eligible u frame := by
  intro sent
  exact (Nat.ne_of_lt (never_reused path)) (queued.1.symm.trans sent.1)

theorem delivery_authorized {s u f} (intent : Reachable s.intent) (ok : Placed s.intent s.hosts cap)
    (path : After cap s u) (sent : Eligible u f) :
    u.intent.published f.track ∧ u.intent.joined f.track.owner ∧ u.intent.joined f.viewer ∧
      f.track.owner.room = f.viewer.room :=
  route_authorized (history_safe intent ok path).1 sent.2

end Sfu
