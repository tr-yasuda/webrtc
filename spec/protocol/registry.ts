import assert from "node:assert/strict";
import { globSync, readFileSync } from "node:fs";
import { Ajv2020 } from "ajv/dist/2020.js";
import root from "./schema.json" with { type: "json" };

const base = new URL("schema.json", import.meta.url);
const validator = new Ajv2020({ strict: true });
const definitions: Record<string, unknown> = root.$defs;

export function documents(suffix: "schema" | "examples"): string[] {
  return globSync(`**/*.${suffix}.json`, { cwd: import.meta.dirname }).sort();
}

export function readDocument(file: string) {
  return JSON.parse(readFileSync(new URL(file, base), "utf8"));
}

for (const file of documents("schema")) {
  const schema = readDocument(file);
  for (const name of Object.keys(schema.$defs)) {
    const expected = { $ref: `${file}#/$defs/${name}` };
    assert.deepEqual(definitions[name], expected, `Check schema.json entry for ${name} in ${file}`);
  }
  validator.addSchema(schema, new URL(file, base).href);
}

validator.addSchema(root, base.href);
for (const name of Object.keys(root.$defs)) {
  assert.ok(validator.getSchema(`${base.href}#/$defs/${name}`), name);
}

export function validate(name: string, value: unknown, valid = true, label = name) {
  const check = validator.getSchema(`${base.href}#/$defs/${name}`);
  assert.ok(check, name);
  const accepted = check(value);
  if (accepted !== valid) {
    const reason = accepted ? "expected rejection" : validator.errorsText(check.errors);
    assert.fail(`${label}: ${reason}`);
  }
  if (valid && (name === "ClientMessage" || name === "ServerMessage")) {
    assert.ok(validator.validate(base.href, value), label);
  }
}
