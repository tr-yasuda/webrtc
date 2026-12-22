#!/usr/bin/env bash
set -euo pipefail
cd ..
pnpm run tsgo -p tsconfig.json
pnpm exec oxlint --deny-warnings tests vitest.config.ts
pnpm exec oxfmt --check tests/protocol vitest.config.ts package.json tsconfig.json
pnpm exec vitest run
cargo fmt --all --check
cargo fmt --manifest-path fuzz/Cargo.toml --check
cargo clippy --locked --all-targets --workspace -- -D warnings
cargo nextest run --locked --workspace
cargo test --locked --workspace --doc
cargo fuzz run --sanitizer none wire_counter -- -runs=1000
