import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { dirname, relative } from "node:path";
import { test } from "node:test";

function query(command, args) {
  return JSON.parse(execFileSync(command, args, { encoding: "utf8", maxBuffer: 8 * 1024 * 1024 }));
}

const { projects } = query("moon", ["query", "projects"]);
const byPath = new Map(projects.map((project) => [project.source, project]));

function projectAt(path) {
  const source = relative(process.cwd(), path);
  const project = byPath.get(source);
  assert.ok(project, `moon does not recognize ${source}`);
  return project;
}

test("moon tracks local Cargo dependencies and their scope", () => {
  const { packages } = query("cargo", [
    "metadata",
    "--locked",
    "--format-version",
    "1",
    "--no-deps",
  ]);
  assert.ok(packages.length > 0);
  for (const crate of packages) {
    const owner = projectAt(dirname(crate.manifest_path));
    for (const dep of crate.dependencies.filter((d) => d.path)) {
      const target = projectAt(dep.path);
      const scope =
        dep.kind === "dev" ? "development" : dep.kind === "build" ? "build" : "production";
      assert.ok(
        owner.dependencies?.some((edge) => edge.id === target.id && edge.scope === scope),
        `missing ${scope} dependency: ${owner.id} -> ${target.id}`,
      );
    }
  }
});

test("SDK checks can run without a distribution build, server or model checker", () => {
  const sdk = byPath.get("packages/javascript-sdk");
  const seen = new Set();
  function visit(id) {
    if (seen.has(id)) return;
    const task = sdk.tasks[id];
    assert.ok(task, `missing local javascript-sdk:${id}`);
    seen.add(id);
    for (const { target } of task.deps ?? []) {
      assert.ok(target.startsWith("javascript-sdk:"), `unexpected dependency ${target}`);
      visit(target.split(":")[1]);
    }
  }
  visit("check");
  for (const id of ["typecheck", "oxlint", "oxfmt", "test"]) {
    assert.ok(seen.has(id), `javascript-sdk:check skips ${id}`);
  }
  assert.ok(!seen.has("build"), "javascript-sdk:check must run without building dist");
});
