import { fileURLToPath } from "node:url";
import { defineProject } from "vitest/config";

export default defineProject({
  resolve: {
    alias: {
      "./server-message.js": fileURLToPath(
        new URL("./scripts/server-message.mjs", import.meta.url),
      ),
    },
  },
  test: {
    name: "javascript-sdk",
    environment: "node",
    include: ["src/**/*.test.ts"],
  },
});
