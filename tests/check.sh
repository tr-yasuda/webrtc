#!/usr/bin/env bash
set -euo pipefail
cd ..
export JOIN_TRACES
JOIN_TRACES=$(mktemp -d)
trap 'rm -rf "$JOIN_TRACES"' EXIT
(cd spec && bash scripts/join-traces.sh "$JOIN_TRACES")
cargo fmt --check
cargo clippy --locked --all-targets -- -D warnings
cargo test --locked
node --test tests/session.mjs
