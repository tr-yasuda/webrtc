module capacity {
  import limits.* from "./limits"
  type Usage = { members: int, publications: int, own: int, subscriptions: int }
  pure def admit(op: str, used: Usage, known: bool, sameBody: bool, space: bool): str =
    if (known) (if (sameBody) "replay" else "IDEMPOTENCY_CONFLICT")
    else if (op == "stop") "reserved"
    else if (not(space) or (op == "join" and used.members >= maxMembers)
      or (op == "publish" and (used.publications >= maxPublications or used.own >= maxOwn))
      or (op == "subscribe" and used.subscriptions >= maxSubscriptions)) "RESOURCE_LIMIT"
    else "commit"
  pure def addBinding(bytes: int, sections: int, migrating: bool, spare: bool): str =
    if (bytes > maxMessageBytes) (if (migrating) "cancelCandidate" else "RESOURCE_LIMIT")
    else if (sections <= maxSections) "apply"
    else if (spare) "migrate" else "RESOURCE_LIMIT"
}
