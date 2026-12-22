import Sfu.Placement

namespace Sfu

def Route (p : Intent) (h : Hosts) (t : Publication) (i : Member) (src dst : Slot) : Prop :=
  p.subscribed t i ∧ h t.owner = some src ∧ h i = some dst

def Relay (p : Intent) (h : Hosts) (t : Publication) (node : Nat) : Prop :=
  ∃ i src dst, Route p h t i src dst ∧ dst.node = node ∧ src.node ≠ node

theorem route_authorized {p h t i src dst} (live : Reachable p) (route : Route p h t i src dst) :
    p.published t ∧ p.joined t.owner ∧ p.joined i ∧ t.owner.room = i.room := by
  obtain ⟨_, _, subscriptions⟩ := reachable_valid live
  obtain ⟨published, _, _, _⟩ := subscriptions t i route.1
  exact ⟨published, isolation live t i route.1⟩

theorem relay_shared {p h t i j src dst} (r : Route p h t i src dst)
    (livePub : p.published t) (remote : src.node ≠ dst.node) (other : i ≠ j) :
    let q := { p with subscribed := fun x y => p.subscribed x y ∧ ¬(x = t ∧ y = j) }
    Relay q (releaseUnused q h) t dst.node := by
  intro q
  have sub : q.subscribed t i := ⟨r.1, fun eq => other eq.2⟩
  have needDst : Needs q i := ⟨t, Or.inr sub⟩
  have needSrc : Needs q t.owner := ⟨t, Or.inl ⟨livePub, rfl⟩⟩
  refine ⟨i, src, dst, ⟨sub, ?_, ?_⟩, rfl, remote⟩
  · simp [releaseUnused, needSrc, r.2.1]
  · simp [releaseUnused, needDst, r.2.2]

theorem relay_unused {p : Intent} {h : Hosts} {t n}
    (last : ∀ i dst, h i = some dst → dst.node = n → ¬p.subscribed t i) :
    ¬Relay p h t n := by
  rintro ⟨i, _, dst, route, eq, _⟩
  exact last i dst route.2.2 eq route.1

end Sfu
