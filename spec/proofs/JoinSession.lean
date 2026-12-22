import Quint

quint_module "../quint/joinSession.qnt" (invariants := [uniqueMember])
#gen_steps

theorem uniqueMember_holds : holds% uniqueMember := by
  apply reachable_induction
  · intro th s _ initialState
    cases initialState
    simp [uniqueMember, FieldRepresentation.get, getFrom, id]
  · intro th s u _ ih hstep
    cases hstep <;> try exact ih
    all_goals simp [uniqueMember, FieldRepresentation.get, getFrom, id] at *
    all_goals grind

end joinSession
