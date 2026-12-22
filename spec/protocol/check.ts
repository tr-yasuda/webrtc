import { checkMigration } from "./migration.ts";
import assert from "node:assert/strict";
import { Ajv2020, type ValidateFunction } from "ajv/dist/2020.js";
import schema from "./schema.json" with { type: "json" };
import examples from "./examples.json" with { type: "json" };

const validator = new Ajv2020({ strict: true });
validator.addSchema(schema, "urn:sfu:protocol");
const definitions = new Map<string, ValidateFunction>();
for (const name of Object.keys(schema.$defs)) {
  const check = validator.getSchema(`urn:sfu:protocol#/$defs/${name}`);
  assert.ok(check, name);
  definitions.set(name, check);
}

function validate(name: string, value: unknown, valid = true, label = name) {
  const check = definitions.get(name);
  assert.ok(check, name);
  const accepted = check(value);
  assert.equal(accepted, valid, `${label}: ${validator.errorsText(check.errors)}`);
}

const names = new Set<string>();
for (const example of examples) {
  assert.ok(!names.has(example.name), example.name);
  names.add(example.name);
  validate(example.schema, example.value, example.valid, example.name);
  if (example.valid && ["ClientMessage", "ServerMessage"].includes(example.schema)) {
    assert.ok(validator.validate("urn:sfu:protocol", example.value), example.name);
  }
}
assert.ok(names.size > 0);
checkMigration(validate, process.argv[2]);
console.log(`Protocol: ${definitions.size} definitions, ${names.size} examples passed`);
