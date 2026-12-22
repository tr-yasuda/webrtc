import Quint

quint_module "../quint/reconnect.qnt" (invariants := [microphone])
#gen_steps

theorem microphone_holds : holds% microphone := by
  apply reachable_induction
  · intro th s _ startState
    cases startState
    exact Or.inr ⟨⟨⟨rfl, by decide⟩, by decide⟩, by decide⟩
  · intro th s u _ ih hstep
    change (¬s.s.sending = true) ∨
      (((s.s.joined = true ∧ ¬s.s.muted = true) ∧ ¬s.s.exited = true) ∧ s.s.current ≠ -1) at ih
    change (¬u.s.sending = true) ∨
      (((u.s.joined = true ∧ ¬u.s.muted = true) ∧ ¬u.s.exited = true) ∧ u.s.current ≠ -1)
    cases hstep <;> try exact ih
    all_goals simp only [reconnect.none, committable, FieldRepresentation.get, getFrom,
      id, Bool.and_eq_true, Bool.not_eq_true] at *
    all_goals grind

end reconnect
