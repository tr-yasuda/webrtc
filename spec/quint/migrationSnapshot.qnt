module migrationSnapshot {
  import limits.* from "./limits"

  type Route = { subscription: int, publisher: int, subscriber: int, phase: str }
  pure val current = 0
  pure val candidate = 1
  pure def owner(subscription: int): int = subscription / maxOwn
  pure def paths(subscription: int, moveSource: bool, moveViewer: bool): List[Route] = {
    val source = 2 + owner(subscription) * 2
    val active = { subscription: subscription, publisher: source, subscriber: current, phase: "active" }
    val trial = active.with("phase", "preparing")
    List(active)
      .concat(if (moveViewer) List(trial.with("subscriber", candidate)) else List())
      .concat(if (moveSource) List(trial.with("publisher", source + 1)) else List())
  }

  pure val subscriptions = range(0, maxSubscriptions)
  pure val routes = subscriptions.foldl(List(), (rs, i) => rs.concat(paths(i, true, true)))
  pure val bindings = range(0, routes.length()).select(i => routes[i].subscriber == current)
  pure val owners = subscriptions.foldl(List(), (ids, i) => ids.append(owner(i)))
  pure val publishers = range(0, (maxSubscriptions + maxOwn - 1) / maxOwn)
  pure val bounds = { members: maxMembers, publications: maxPublications,
    subscriptions: maxSubscriptions, sections: maxSections, bytes: maxMessageBytes }

  var snapshot: { publishers: List[int], owners: List[int], routes: List[Route],
    bindings: List[int], current: int, candidate: int,
    bounds: { members: int, publications: int, subscriptions: int, sections: int, bytes: int } }
  action init = snapshot' = { publishers: publishers, owners: owners, routes: routes,
    bindings: bindings, current: current, candidate: candidate, bounds: bounds }
  action step = snapshot' = snapshot
}
