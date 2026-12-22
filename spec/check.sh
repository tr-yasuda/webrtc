#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
export QUINT_HOME="$PWD/.cache/.quint"

pnpm exec tsc
trace=$(mktemp)
trap 'rm -f "$trace"' EXIT
pnpm exec quint run quint/migrationSnapshot.qnt --backend=typescript --max-steps=0 \
  --max-samples=1 --out-itf="$trace" --verbosity=0
node protocol/check.ts "$trace"
lake build
for suite in quint/scenarios.qnt quint/*Tests.qnt; do
  pnpm exec quint test "$suite" --backend=typescript --max-samples=1
done

verify() {
  local model=$1
  shift
  pnpm exec quint verify "quint/$model.qnt" --backend=veil "$@"
}

verify sfu
verify replay
verify reconnect --temporal=reclaimed
verify ownership --temporal=released
verify authority
verify signaling
verify recoveryWindow
verify joinOutcome
verify playback
verify egress
verify keys
verify keyCache
verify evacuation --init=start --temporal=completes

verify sfu --invariant=noLoopback --proofs=proofs/Loopback.lean
verify reconnect --invariant=departed --proofs=proofs/Departure.lean
verify reconnect --invariant=microphone --proofs=proofs/Microphone.lean
verify authority --invariant=recorded --proofs=proofs/Recorded.lean
verify egress --invariant=egressSafe --proofs=proofs/Egress.lean
