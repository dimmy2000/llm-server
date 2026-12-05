#!/usr/bin/env bash
# Canonical p2p-off baseline: prefill -> parallel solo -> parallel c2.
# No model swaps: qwen3.8-27b is resident before the window starts.
set -uo pipefail
D="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
BENCH="/home/dimmy/projects/00 infra/llm-bench"
SENTINEL="$D/.bench-done"
rm -f "$SENTINEL"

free -m > "$D/free-before.txt"
docker compose logs -f --tail 0 llama-swap > "$D/llama-swap-window.log" 2>&1 &
LOGPID=$!

mark() { printf '%s %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$1" >> "$D/run-times.txt"; }

mark "prefill start"
cd "$BENCH"
URL=http://localhost:8080 MODEL=qwen3.8-27b DEPTHS=40000,150000,190000 \
  RUNS=3 DECODE_PROBE=1 DECODE_RUNS=3 QUIET=1 FLUSH=0 \
  ./bench-real-prefill.sh > "$D/prefill.out" 2>&1
echo $? > "$D/prefill.exit"
mark "prefill end"

mark "parallel solo start"
./bench-parallel-decode.py --url http://localhost:8080 --model qwen3.8-27b \
  --data-dir ./realdata --chunk-depth 40000 --solo --runs 2 --chunk-offset 0 \
  > "$D/parallel-solo.out" 2>&1
echo $? > "$D/parallel-solo.exit"
mark "parallel solo end"

mark "parallel c2 start"
./bench-parallel-decode.py --url http://localhost:8080 --model qwen3.8-27b \
  --data-dir ./realdata --chunk-depth 40000 --concurrency 2 --runs 3 \
  --chunk-offset 100 > "$D/parallel-c2.out" 2>&1
echo $? > "$D/parallel-c2.exit"
mark "parallel c2 end"

free -m > "$D/free-after.txt"
kill "$LOGPID" 2>/dev/null || true
touch "$SENTINEL"
mark "all done"
