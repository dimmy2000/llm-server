#!/usr/bin/env bash
# Sample free VRAM (both GPUs) every 5s until the sentinel file appears.
# Usage: vram-monitor.sh <sentinel> <outfile>
set -uo pipefail
SENTINEL="$1"
OUT="$2"
while [[ ! -e "$SENTINEL" ]]; do
  printf '%s ' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" >> "$OUT"
  nvidia-smi --query-gpu=index,memory.free --format=csv,noheader,nounits \
    | tr '\n' ' ' >> "$OUT"
  printf '\n' >> "$OUT"
  sleep 5
done
