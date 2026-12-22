import { globSync, readFileSync } from "node:fs";
import { Ajv2020 } from "ajv/dist/2020.js";

const directory = new URL("../../../spec/protocol/", import.meta.url);
const base = "https://webrtc.invalid/protocol/";
export const ajv = new Ajv2020({ strict: true, code: { source: true }, inlineRefs: false });
for (const file of ["schema.json", ...globSync("**/*.schema.json", { cwd: directory })]) {
  const schema = JSON.parse(readFileSync(new URL(file, directory), "utf8"));
  ajv.addSchema(schema, new URL(file, base).href);
}
const validate = ajv.getSchema(base + "schema.json#/$defs/ServerMessage");
if (!validate) throw new Error("ServerMessage schema not found");
export default validate;
