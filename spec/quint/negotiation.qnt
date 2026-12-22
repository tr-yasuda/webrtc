module negotiation {
  type Section = { mid: int, kind: str, direction: str, target: int, publishing: bool,
    active: bool, codec: bool }
  type Offer = { snapshot: bool, stable: bool, pending: bool, dirty: bool }
  pure def offerDue(o: Offer): bool = o.snapshot and o.stable and not(o.pending) and o.dirty
  pure def compatible(s: Section): bool =
    Set("audio","video").contains(s.kind)
      and s.direction == (if (s.publishing) "sendonly" else "recvonly")
  pure def unique(sections: Set[Section]): bool = all {
    sections.map(s => s.mid).size() == sections.size(),
    val bound = sections.filter(s => s.active)
    bound.map(s => (s.publishing, s.target)).size() == bound.size(),
  }
  // target は公開 ID または経路 ID。割り当てのない場合は -1 とする。
  pure def valid(s: Section, history: Set[Section], authorized: Set[(bool,int,str)]): bool = {
    val previous = history.filter(old => old.mid == s.mid)
    all {
      previous.forall(old => old.kind == s.kind),
      if (not(s.active)) s.target == -1 and Set("audio", "video").contains(s.kind)
      else all {
        compatible(s), authorized.contains((s.publishing, s.target, s.kind)),
        previous.forall(old =>
          old.active and old.target == s.target and old.publishing == s.publishing and s.codec),
      },
    }
  }
  pure def preflight(sections: Set[Section], history: Set[Section], authorized: Set[(bool,int,str)],
      bundle: bool, mux: bool, current: bool): bool = all {
    bundle, mux, current, unique(sections), sections.forall(s => valid(s, history, authorized)),
    history.map(old => old.mid).subseteq(sections.map(s => s.mid)),
  }
  pure def answer(s: Section): str =
    if (not(s.active and s.codec)) "rejectSection"
    else if (s.publishing) "recvonly" else "sendonly"
  pure def afterFailure(knownUnapplied: bool, irreversible: bool): str =
    if (irreversible) "discardAndRecover" else if (knownUnapplied) "rollback" else "lookup"
}
