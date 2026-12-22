import Sfu.Migration

namespace Sfu

inductive Change (cap : Nat → Nat) : Snapshot → Snapshot → Prop where
  | intent (s : Snapshot) (q : Intent) (e : Edit s.intent q) :
      Change cap s ⟨q, releaseUnused q s.hosts, s.revision + 1⟩
  | attach (s : Snapshot) (i : Member) (a : Slot)
      (fits : a.index < cap a.node) (needed : Needs s.intent i) (absent : s.hosts i = none)
      (free : ∀ j, s.hosts j ≠ some a) :
      Change cap s { s with hosts := assign s.hosts i a, revision := s.revision + 1 }
  | crash (s : Snapshot) (n : Nat) :
      Change cap s { s with hosts := lost s.hosts n, revision := s.revision + 1 }
  | move {s a u accepting muted} (c : Commit cap accepting muted s a u) : Change cap s u
  | invalidate (s : Snapshot) : Change cap s { s with revision := s.revision + 1 }

inductive After (cap : Nat → Nat) : Snapshot → Snapshot → Prop where
  | first {s u} : Change cap s u → After cap s u
  | more {s u v} : After cap s u → Change cap u v → After cap s v

variable {cap : Nat → Nat}

theorem revision_increases {s u} (c : Change cap s u) : s.revision < u.revision := by
  cases c with
  | move evidence => cases evidence; exact Nat.lt_succ_self _
  | _ => exact Nat.lt_succ_self _

theorem state_preserved {s u} (intent : Reachable s.intent) (ok : Placed s.intent s.hosts cap)
    (c : Change cap s u) : Reachable u.intent ∧ Placed u.intent u.hosts cap := by
  cases c with
  | intent _ e => exact ⟨.step intent e, release_safe ok⟩
  | attach _ _ fits needed _ free => exact ⟨intent, assign_safe ok needed fits free⟩
  | crash n => exact ⟨intent, failure_safe ok n⟩
  | move evidence =>
    obtain ⟨placed, eq, _⟩ := commit_safe ok evidence
    exact ⟨eq.symm ▸ intent, placed⟩
  | invalidate => exact ⟨intent, ok⟩

theorem never_reused {s u} (path : After cap s u) : s.revision < u.revision := by
  induction path with
  | first c => exact revision_increases c
  | more _ c ih => exact Nat.lt_trans ih (revision_increases c)

theorem history_safe {s u} (intent : Reachable s.intent) (ok : Placed s.intent s.hosts cap)
    (path : After cap s u) : Reachable u.intent ∧ Placed u.intent u.hosts cap := by
  induction path with
  | first c => exact state_preserved intent ok c
  | more _ c ih => exact state_preserved ih.1 ih.2 c

end Sfu
