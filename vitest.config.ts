import { defineConfig } from "vitest/config";

export default defineConfig({
  test: {
    include: ["{apps,packages,spec,tests}/**/*.test.{ts,js}"],
    exclude: ["**/node_modules/**", "**/.cache/**", "**/target/**"],
  },
});
