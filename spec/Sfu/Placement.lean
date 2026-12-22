import Sfu.PubSub

namespace Sfu

structure Slot where
  node : Nat
  index : Nat
  deriving DecidableEq

abbrev Hosts := Member → Option Slot

def Needs (p : Intent) (i : Member) : Prop :=
  ∃ t, (p.published t ∧ t.owner = i) ∨ p.subscribed t i

def Placed (p : Intent) (h : Hosts) (cap : Nat → Nat) : Prop :=
  (∀ i a, h i = some a → Needs p i ∧ a.index < cap a.node) ∧
  (∀ i j a, h i = some a → h j = some a → i = j)

def assign (h : Hosts) (i : Member) (a : Slot) : Hosts :=
  fun j => if j = i then some a else h j

def lost (h : Hosts) (node : Nat) : Hosts :=
  fun i => (h i).filter (fun a => a.node != node)

noncomputable def releaseUnused (p : Intent) (h : Hosts) : Hosts := by
  classical
  exact fun i => if Needs p i then h i else none

theorem assign_safe {p h cap i a} (ok : Placed p h cap) (needed : Needs p i)
    (fits : a.index < cap a.node) (free : ∀ j, h j ≠ some a) :
    Placed p (assign h i a) cap := by
  unfold Placed assign at *
  grind

theorem release_safe {p q h cap} (ok : Placed p h cap) :
    Placed q (releaseUnused q h) cap := by
  unfold Placed releaseUnused at *
  grind

theorem failure_safe {p h cap} (ok : Placed p h cap) (n : Nat) :
    Placed p (lost h n) cap := by
  unfold Placed lost at *
  simp only [Option.filter_eq_some_iff]
  grind

theorem idle_no_slots {p h cap} (ok : Placed p h cap) (i : Member)
    (idle : ¬Needs p i) : h i = none := by
  cases e : h i with
  | none => rfl
  | some a => exact False.elim (idle (ok.1 i a e).1)

end Sfu
