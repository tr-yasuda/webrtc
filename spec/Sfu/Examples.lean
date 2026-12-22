import Sfu.Forwarding

namespace Sfu.Examples

private def room : Room := ⟨0, 0⟩
private def owner : Member := ⟨room, 0, 0⟩
private def viewer : Member := ⟨room, 1, 0⟩
private def track : Publication := ⟨owner, 0⟩
private def src : Slot := ⟨1, 0⟩
private def dst : Slot := ⟨2, 0⟩
private def target : Slot := ⟨1, 1⟩

example : ∃ p, Reachable p ∧ p.subscribed track viewer := by
  have r := Reachable.step .initial (.create empty room)
  have a := Reachable.step r (.join _ owner (Or.inl rfl))
  have b := Reachable.step a (.join _ viewer (Or.inl rfl))
  have t := Reachable.step b (.publish _ track (Or.inr (Or.inl rfl)))
  have sub := Reachable.step t (.subscribe _ track viewer (Or.inl rfl) (Or.inl rfl) rfl (by decide))
  exact ⟨_, sub, Or.inl ⟨rfl, rfl⟩⟩

private def hosts : Hosts := assign (assign (fun _ => none) owner src) viewer dst
private def attempt : Attempt := ⟨0, viewer, target, True, fun _ _ => True⟩

example (p : Intent) (sub : p.subscribed track viewer) :
    let s : Snapshot := ⟨p, hosts, 0⟩
    ∃ u, Commit (fun _ => 2) (fun _ => True) (fun _ => False) s attempt u ∧
      Route u.intent u.hosts track viewer src target ∧ ¬Relay u.intent u.hosts track 2 := by
  intro s
  have free : ∀ i, hosts i ≠ some target := by
    intro i
    unfold hosts assign
    split <;> first | decide | split <;> simp [src, target]
  refine ⟨_, .switch s attempt rfl trivial (by decide) free dst (by rfl)
    (by decide) ⟨trivial, fun _ _ _ _ _ _ _ => trivial⟩, ⟨sub, rfl, rfl⟩, ?_⟩
  apply relay_unused
  intro i d atSlot atNode
  change assign hosts viewer target i = some d at atSlot
  unfold hosts assign at atSlot
  simp [target, src, dst] at atSlot
  grind

example (p : Intent) (sub : p.subscribed track viewer) :
    ¬Commit (fun _ => 2) (fun _ => True) (fun _ => False) ⟨p, hosts, 0⟩
      { attempt with received := fun _ _ => False } u := by
  intro c
  cases c with
  | switch _ _ _ _ _ _ _ ready =>
    exact ready.2 track viewer src dst ⟨sub, rfl, rfl⟩ (Or.inr rfl) (by simp)

end Sfu.Examples
