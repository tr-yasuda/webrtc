import Quint

quint_module "../quint/egress.qnt" (invariants := [egressSafe])
#gen_steps

theorem egressSafe_holds : holds% egressSafe := by
  apply reachable_induction
  · intro th s _ startState
    cases startState
    simp [egressSafe, routeSafe, route, FieldRepresentation.get, getFrom, id]
  · intro th s u _ ih hstep
    cases hstep <;> try exact ih
    all_goals simp only [egressSafe, routeSafe, selected, withRoute, maySend, canIssue,
      confirmed, FieldRepresentation.get, getFrom, id, Bool.and_eq_true,
      Bool.or_eq_true, Bool.not_eq_true] at *
    all_goals grind

end egress
