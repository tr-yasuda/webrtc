import { checkMigration } from "./migration.mjs";
import assert from "node:assert/strict";
import Ajv from "ajv/dist/2020.js";
import schema from "./schema.json" with { type: "json" };
import examples from "./examples.json" with { type: "json" };

const validator = new Ajv({ strict: true });
validator.addSchema(schema, "urn:sfu:protocol");
const definitions = new Map();
for (const name of Object.keys(schema.$defs)) {
  const check = validator.getSchema(`urn:sfu:protocol#/$defs/${name}`);
  assert.ok(check, name);
  definitions.set(name, check);
}

const names = new Set();
for (const example of examples) {
  assert.ok(!names.has(example.name), example.name);
  names.add(example.name);
  const check = definitions.get(example.schema);
  assert.ok(check, example.schema);
  assert.equal(check(example.value), example.valid, example.name);
  if (example.valid && ["ClientMessage", "ServerMessage"].includes(example.schema)) {
    assert.ok(validator.validate("urn:sfu:protocol", example.value), example.name);
  }
}
assert.ok(names.size > 0);
checkMigration(definitions);
console.log(`Protocol: ${definitions.size} definitions, ${names.size} examples passed`);
