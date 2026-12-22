module migrationSnapshotTests {
  import migrationSnapshot.* from "./migrationSnapshot"
  run pathTest = assert(all {
    paths(0, false, false).length() == 1,
    paths(0, true, false).length() == 2,
    paths(0, false, true).length() == 2,
    paths(0, true, true) == List(
      { subscription: 0, publisher: 2, subscriber: 0, phase: "active" },
      { subscription: 0, publisher: 2, subscriber: 1, phase: "preparing" },
      { subscription: 0, publisher: 3, subscriber: 0, phase: "preparing" }),
  })
  run simultaneousTest = assert(all {
    publishers.length() + 1 <= bounds.members, owners.length() <= bounds.publications,
    routes.length() == subscriptions.length() * 3,
    bindings.length() <= bounds.sections,
    bindings.indices().forall(mid => routes[bindings[mid]].subscriber == current),
    bindings.indices().map(mid => bindings[mid]).size() == bindings.length(),
    subscriptions.indices().forall(i => bindings.select(j => routes[j].subscription == i).length() == 2),
  })
}
