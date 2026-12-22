#!/usr/bin/env bash
set -euo pipefail
for suite in quint/*Tests.qnt; do
  quint test "$suite" --backend=typescript --max-samples=1
done
