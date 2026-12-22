#!/usr/bin/env bash
set -euo pipefail
export QUINT_HOME="$PWD/.cache/.quint"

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
verify joinSession --temporal=canExit
verify playback
verify egress
verify keys
verify keyCache
verify evacuation --init=start --temporal=completes
