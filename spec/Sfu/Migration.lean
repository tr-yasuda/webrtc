import Sfu.Resources

namespace Sfu

structure Snapshot where
  intent : Intent
  hosts : Hosts
  revision : Nat

structure Attempt where
  base : Nat
  who : Member
  target : Slot
  connected : Prop
  received : Publication → Member → Prop

def Ready (s : Snapshot) (a : Attempt) (muted : Publication → Prop) : Prop :=
  a.connected ∧ ∀ t i src dst, Route s.intent s.hosts t i src dst →
    (a.who = t.owner ∨ a.who = i) → ¬muted t → a.received t i

inductive Commit (cap : Nat → Nat) (accepting : Nat → Prop) (muted : Publication → Prop) :
    Snapshot → Attempt → Snapshot → Prop where
  | switch (s : Snapshot) (a : Attempt) (current : a.base = s.revision)
      (available : accepting a.target.node) (fits : a.target.index < cap a.target.node)
      (free : ∀ j, s.hosts j ≠ some a.target)
      (old : Slot) (active : s.hosts a.who = some old) (remote : old.node ≠ a.target.node)
      (ready : Ready s a muted) :
      Commit cap accepting muted s a
        { s with hosts := assign s.hosts a.who a.target, revision := s.revision + 1 }

variable {cap : Nat → Nat} {accepting : Nat → Prop} {muted : Publication → Prop}
  {s u : Snapshot} {a : Attempt}

theorem commit_safe (ok : Placed s.intent s.hosts cap) (c : Commit cap accepting muted s a u) :
    Placed u.intent u.hosts cap ∧ u.intent = s.intent ∧ u.revision = s.revision + 1 := by
  cases c with
  | switch _ _ fits free old active _ _ =>
    exact ⟨assign_safe ok (ok.1 _ old active).1 fits free, rfl, rfl⟩

theorem stale_rejected (old : a.base < s.revision) : ¬Commit cap accepting muted s a u := by
  intro c
  cases c
  omega

theorem route_continues (c : Commit cap accepting muted s a u)
    {t i src dst} (r : Route s.intent s.hosts t i src dst) :
    ∃ x y, Route u.intent u.hosts t i x y := by
  cases c
  refine ⟨if t.owner = a.who then a.target else src, if i = a.who then a.target else dst, ?_⟩
  simp [Route, assign, r.1, r.2.1, r.2.2] <;> grind

theorem single_destination (c : Commit cap accepting muted s a u)
    (slot : Slot) (selected : u.hosts a.who = some slot) : slot = a.target := by
  cases c
  simpa [assign, eq_comm] using selected

end Sfu
