namespace Sfu

structure Room where
  tenant : Nat
  id : Nat
  deriving DecidableEq

structure Member where
  room : Room
  id : Nat
  incarnation : Nat
  deriving DecidableEq

structure Publication where
  owner : Member
  id : Nat
  deriving DecidableEq

structure Intent where
  rooms : Room → Prop
  joined : Member → Prop
  published : Publication → Prop
  subscribed : Publication → Member → Prop

def empty : Intent :=
  ⟨fun _ => False, fun _ => False, fun _ => False, fun _ _ => False⟩

def Intent.Valid (p : Intent) : Prop :=
  (∀ i, p.joined i → p.rooms i.room) ∧
  (∀ t, p.published t → p.joined t.owner) ∧
  (∀ t i, p.subscribed t i → p.published t ∧ p.joined i ∧ t.owner.room = i.room ∧ t.owner ≠ i)

inductive Edit : Intent → Intent → Prop where
  | create (p : Intent) (r : Room) :
      Edit p { p with rooms := fun x => x = r ∨ p.rooms x }
  | join (p : Intent) (i : Member) (existsRoom : p.rooms i.room) :
      Edit p { p with joined := fun x => x = i ∨ p.joined x }
  | publish (p : Intent) (t : Publication) (present : p.joined t.owner) :
      Edit p { p with published := fun x => x = t ∨ p.published x }
  | subscribe (p : Intent) (t : Publication) (i : Member)
      (live : p.published t) (present : p.joined i) (same : t.owner.room = i.room) (other : t.owner ≠ i) :
      Edit p { p with subscribed := fun x y => (x = t ∧ y = i) ∨ p.subscribed x y }
  | unsubscribe (p : Intent) (t : Publication) (i : Member) :
      Edit p { p with subscribed := fun x y => p.subscribed x y ∧ ¬(x = t ∧ y = i) }
  | unpublish (p : Intent) (t : Publication) :
      Edit p { p with
        published := fun x => p.published x ∧ x ≠ t
        subscribed := fun x i => p.subscribed x i ∧ x ≠ t }
  | leave (p : Intent) (i : Member) :
      Edit p { p with
        joined := fun x => p.joined x ∧ x ≠ i
        published := fun x => p.published x ∧ x.owner ≠ i
        subscribed := fun x y => p.subscribed x y ∧ x.owner ≠ i ∧ y ≠ i }

theorem edit_valid {p q : Intent} (valid : p.Valid) (e : Edit p q) : q.Valid := by
  cases e <;> unfold Intent.Valid at * <;> dsimp only <;> grind

inductive Reachable : Intent → Prop where
  | initial : Reachable empty
  | step {p q} : Reachable p → Edit p q → Reachable q

theorem reachable_valid {p : Intent} (h : Reachable p) : p.Valid := by
  induction h with
  | initial => simp [empty, Intent.Valid]
  | step _ e ih => exact edit_valid ih e

theorem isolation {p : Intent} (h : Reachable p) (t : Publication) (i : Member)
    (sub : p.subscribed t i) :
    p.joined t.owner ∧ p.joined i ∧ t.owner.room = i.room := by
  obtain ⟨_, pub, subs⟩ := reachable_valid h
  obtain ⟨live, joined, same, _⟩ := subs t i sub
  exact ⟨pub t live, joined, same⟩

theorem no_loopback {p : Intent} (h : Reachable p) (t : Publication) :
    ¬p.subscribed t t.owner := by
  intro sub
  obtain ⟨_, _, subscriptions⟩ := reachable_valid h
  obtain ⟨_, _, _, differentMembers⟩ := subscriptions t t.owner sub
  exact differentMembers rfl

end Sfu
