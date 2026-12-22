#!/usr/bin/env bash
set -euo pipefail
export QUINT_HOME="$PWD/.cache/.quint"

pnpm exec quint verify quint/sfu.qnt --backend=veil --invariant=noLoopback --proofs=proofs/Loopback.lean
pnpm exec quint verify quint/reconnect.qnt --backend=veil --invariant=departed --proofs=proofs/Departure.lean
pnpm exec quint verify quint/reconnect.qnt --backend=veil --invariant=microphone --proofs=proofs/Microphone.lean
pnpm exec quint verify quint/authority.qnt --backend=veil --invariant=recorded --proofs=proofs/Recorded.lean
pnpm exec quint verify quint/egress.qnt --backend=veil --invariant=egressSafe --proofs=proofs/Egress.lean
pnpm exec quint verify quint/joinSession.qnt --backend=veil --invariant=uniqueMember --proofs=proofs/JoinSession.lean
