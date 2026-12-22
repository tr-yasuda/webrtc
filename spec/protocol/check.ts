import assert from "node:assert/strict";
import { checkMigration } from "./migration.ts";
import { documents, readDocument, validate } from "./registry.ts";
import schema from "./schema.json" with { type: "json" };

const names = new Set<string>();
for (const file of documents("examples")) {
  const examples = readDocument(file);
  assert.ok(Array.isArray(examples) && examples.length > 0, file);
  for (const { name, schema, value, valid } of examples) {
    assert.ok(typeof name === "string" && name && !names.has(name), file);
    assert.equal(typeof valid, "boolean", name);
    names.add(name);
    validate(schema, value, valid, `${file} / ${name}`);
  }
}
assert.ok(names.size > 0);
checkMigration(process.argv[2]);
console.log(
  `Protocol: ${Object.keys(schema.$defs).length} definitions, ${names.size} examples passed`,
);
