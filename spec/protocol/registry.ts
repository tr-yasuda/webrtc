import assert from "node:assert/strict";
import { globSync, readFileSync } from "node:fs";
import { Ajv2020 } from "ajv/dist/2020.js";
import root from "./schema.json" with { type: "json" };

const base = new URL("schema.json", import.meta.url);
const validator = new Ajv2020({ strict: true });
const entries = new Map<string, string>();

export function documents(suffix: string): string[] {
  return globSync(`**/*.${suffix}.json`, { cwd: import.meta.dirname }).sort();
}

export function readDocument(file: string) {
  return JSON.parse(readFileSync(new URL(file, base), "utf8"));
}

for (const file of documents("schema")) {
  const schema = readDocument(file);
  for (const name of Object.keys(schema.$defs)) {
    assert(!entries.has(name), `Duplicate definition: ${name}`);
    entries.set(name, `${file}#/$defs/${name}`);
  }
  validator.addSchema(schema, new URL(file, base).href);
}

validator.addSchema(root, base.href);
for (const [name, ref] of entries) {
  assert.deepEqual(root.$defs[name as keyof typeof root.$defs], { $ref: ref }, name);
}
for (const name of Object.keys(root.$defs)) {
  assert.ok(validator.getSchema(`${base.href}#/$defs/${name}`), name);
}

export function validate(name: string, value: unknown, valid = true, label = name) {
  const check = validator.getSchema(`${base.href}#/$defs/${name}`);
  assert.ok(check, name);
  const accepted = check(value);
  assert.equal(accepted, valid, `${label}: ${validator.errorsText(check.errors)}`);
  if (valid && (name === "ClientMessage" || name === "ServerMessage")) {
    assert.ok(validator.validate(base.href, value), label);
  }
}
