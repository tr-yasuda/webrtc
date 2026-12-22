import { defineProject } from "vitest/config";

export default defineProject({
  test: {
    name: "javascript-sdk",
    environment: "node",
    include: ["test/**/*.test.ts"],
  },
});
