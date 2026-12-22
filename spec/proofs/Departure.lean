import Quint

quint_module "../quint/reconnect.qnt" (invariants := [departed])
#gen_steps

theorem departed_holds : holds% departed := by
  apply reachable_induction
  · intro th s _ startState
    cases startState
    exact Or.inl rfl
  · intro th s u _ ih hstep
    change s.s.joined = true ∨ (s.s.current = -1 ∧ s.s.candidate = -1) at ih
    change u.s.joined = true ∨ (u.s.current = -1 ∧ u.s.candidate = -1)
    cases hstep <;> try exact ih
    all_goals simp only [reconnect.none, reservable, admissible, committable,
      FieldRepresentation.get, getFrom, id, Bool.and_eq_true] at *
    all_goals grind

end reconnect
