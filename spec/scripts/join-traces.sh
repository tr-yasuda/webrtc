#!/usr/bin/env bash
set -euo pipefail

mkdir -p "$1"
pnpm exec quint test quint/joinSessionTests.qnt --backend=typescript --max-samples=1 \
  --out-itf="$1/{test}.itf.json"
