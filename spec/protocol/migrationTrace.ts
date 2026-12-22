import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

export type MigrationSnapshot = {
  bounds: {
    members: number;
    publications: number;
    subscriptions: number;
    sections: number;
    bytes: number;
  };
  publishers: number[];
  owners: number[];
  current: number;
  candidate: number;
  routes: { subscription: number; publisher: number; subscriber: number; phase: string }[];
  bindings: number[];
};

export function readSnapshot(path: string): MigrationSnapshot {
  const trace = JSON.parse(readFileSync(path, "utf8"), (_, value) => {
    if (value && typeof value === "object" && "#bigint" in value) {
      const n = Number(value["#bigint"]);
      assert(Number.isSafeInteger(n));
      return n;
    }
    return value;
  });
  assert.equal(trace["#meta"].status, "ok");
  assert.equal(trace.states.length, 1);
  return trace.states[0].snapshot;
}
