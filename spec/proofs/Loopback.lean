import Quint

quint_module "../quint/sfu.qnt" (invariants := [noLoopback])
set_option maxHeartbeats 4000000 in
#gen_steps

theorem noLoopback_holds : holds% noLoopback := by
  apply reachable_induction
  · intro th s _ startState
    cases startState
    change ¬ «state::sender» ∈ Quint.Set.ofList ([] : List Int)
    simp [Quint.Set.ofList]
  · intro th s u _ ih hstep
    change ¬ «state::sender» ∈ s.p.subs at ih
    change ¬ «state::sender» ∈ u.p.subs
    cases hstep <;> try exact ih
    all_goals simp [Quint.Set.union, Quint.Set.exclude, Quint.Set.ofList] at *
    all_goals grind

end sfu
