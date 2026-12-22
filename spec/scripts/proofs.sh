#!/usr/bin/env bash
set -euo pipefail
export QUINT_HOME="$PWD/.cache/.quint"

quint verify quint/sfu.qnt --backend=veil --invariant=noLoopback --proofs=proofs/Loopback.lean
quint verify quint/reconnect.qnt --backend=veil --invariant=departed --proofs=proofs/Departure.lean
quint verify quint/reconnect.qnt --backend=veil --invariant=microphone --proofs=proofs/Microphone.lean
quint verify quint/authority.qnt --backend=veil --invariant=recorded --proofs=proofs/Recorded.lean
quint verify quint/egress.qnt --backend=veil --invariant=egressSafe --proofs=proofs/Egress.lean
quint verify quint/joinSession.qnt --backend=veil --invariant=uniqueMember --proofs=proofs/JoinSession.lean
