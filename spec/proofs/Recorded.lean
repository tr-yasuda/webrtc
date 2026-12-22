import Quint

quint_module "../quint/authority.qnt" (invariants := [recorded])
#gen_steps

theorem recorded_holds : holds% recorded := by
  apply reachable_induction
  · intro th s _ initialState
    cases initialState
    simp [recorded, FieldRepresentation.get, getFrom, id, Quint.Set.ofList]
  · intro th s u _ ih hstep
    cases hstep <;> try exact ih
    all_goals simp [recorded, FieldRepresentation.get, getFrom, id, Quint.Set.union, Quint.Set.ofList] at *
    all_goals grind

end authority
