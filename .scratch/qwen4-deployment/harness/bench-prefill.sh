#!/usr/bin/env bash
# Prefill + decode-probe замер ОДНОГО Qwen4-движка, запущенного standalone
# (в обход llama-swap). Обёртка над ../llm-bench/bench-real-prefill.sh.
#
#   ./bench-prefill.sh <tag> <url> <model> [outdir]
#
# tag      метка движка/пака, например basalt-nvfp4, strata-balanced, llamacpp-q4
# url      база движка, http://127.0.0.1:8082
# model    model-ID, который принимает движок
# outdir   по умолчанию assets/bench-<tag>; туда лягут prefill.log и prefill.json
#
# Env: DEPTHS (по умолчанию 40000,150000,250000), RUNS (3), DECODE_RUNS (3),
#      MAX_TOKENS (16), DECODE_TOKENS (128), QUIET (1), CLIENT (0).
set -euo pipefail

TAG="${1:?usage: bench-prefill.sh <tag> <url> <model> [outdir]}"
URL="${2:?url}"
MODEL="${3:?model}"
HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
BENCH_DIR="${BENCH_DIR:-$HERE/../../../../llm-bench}"
OUTDIR="${4:-$HERE/assets/bench-$TAG}"

mkdir -p "$OUTDIR"
URL="$URL" MODEL="$MODEL" \
DATA_DIR="$BENCH_DIR/realdata" \
DEPTHS="${DEPTHS:-40000,150000,250000}" \
RUNS="${RUNS:-3}" \
DECODE_PROBE="${DECODE_PROBE:-1}" \
DECODE_RUNS="${DECODE_RUNS:-3}" \
MAX_TOKENS="${MAX_TOKENS:-16}" \
DECODE_TOKENS="${DECODE_TOKENS:-128}" \
QUIET="${QUIET:-1}" \
CLIENT="${CLIENT:-0}" \
JSON_OUT="$OUTDIR/prefill.json" \
    "$BENCH_DIR/bench-real-prefill.sh" 2>&1 | tee "$OUTDIR/prefill.log"

echo "== prefill done: $OUTDIR/prefill.log $OUTDIR/prefill.json"
