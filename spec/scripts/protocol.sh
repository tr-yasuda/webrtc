#!/usr/bin/env bash
set -euo pipefail

trace=$(mktemp)
trap 'rm -f "$trace"' EXIT
pnpm exec quint run quint/migrationSnapshot.qnt --backend=typescript --max-steps=0 \
  --max-samples=1 --out-itf="$trace" --verbosity=0
node protocol/check.ts "$trace"
