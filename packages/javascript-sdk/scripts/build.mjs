import { execFileSync } from "node:child_process";
import { mkdirSync, writeFileSync } from "node:fs";
import standalone from "ajv/dist/standalone/index.js";
import { build } from "rolldown";
import validate, { ajv } from "./server-message.mjs";

execFileSync("tsc", ["-p", "tsconfig.json"], { stdio: "inherit" });
mkdirSync(".cache", { recursive: true });
const input = "./.cache/server-message.cjs";
writeFileSync(input, standalone(ajv, validate));
await build({
  input,
  platform: "browser",
  output: { file: "dist/server-message.js", format: "esm", minify: true },
});
