#!/usr/bin/env bash
set -euo pipefail

mkdir -p "$1"
# moon が再利用する生成先では、削除・改名されたシナリオを今回の結果に含めない。
if [[ "$1" -ef ../.cache/traces ]]; then
  rm -f -- "$1"/*Test.itf.json
fi
quint test quint/joinSessionTests.qnt --backend=typescript --max-samples=1 \
  --out-itf="$1/{test}.itf.json"
