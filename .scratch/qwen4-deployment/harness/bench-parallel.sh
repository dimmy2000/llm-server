#!/usr/bin/env bash
# Параллельный декод solo-vs-x2 на чанках 40k для ОДНОГО Qwen4-движка
# (standalone, в обход llama-swap). Обёртка над ../llm-bench/bench-parallel-decode.py.
#
#   ./bench-parallel.sh <tag> <url> <model> [outdir]
#
# Канон протокола: solo — 2 прогона, x2 — 3 прогона, чанки 40k.
#   прогон 1: --solo --runs 2 --concurrency 2 --chunk-offset 0
#             (solo-слоты 200,201; parallel-слоты 0-3 — бонус, вне канона)
#   прогон 2: --concurrency 2 --runs 3 --chunk-offset 100 (слоты 100-105)
# JSON обоих прогонов сливаются в parallel.json (сырые usage/timings каждого потока).
set -euo pipefail

TAG="${1:?usage: bench-parallel.sh <tag> <url> <model> [outdir]}"
URL="${2:?url}"
MODEL="${3:?model}"
HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
BENCH_DIR="${BENCH_DIR:-$HERE/../../../../llm-bench}"
OUTDIR="${4:-$HERE/assets/bench-$TAG}"
CHUNK_DEPTH="${CHUNK_DEPTH:-40000}"

mkdir -p "$OUTDIR"
PY="${PY:-python3}"

JSON_OUT="$OUTDIR/parallel-run0.json" \
"$BENCH_DIR/bench-parallel-decode.py" --url "$URL" --model "$MODEL" \
    --solo --runs 2 --concurrency 2 --chunk-offset 0 \
    --depth "$CHUNK_DEPTH" --chunk-depth "$CHUNK_DEPTH" \
    2>&1 | tee "$OUTDIR/parallel-solo.log"

JSON_OUT="$OUTDIR/parallel-run100.json" \
"$BENCH_DIR/bench-parallel-decode.py" --url "$URL" --model "$MODEL" \
    --concurrency 2 --runs 3 --chunk-offset 100 \
    --depth "$CHUNK_DEPTH" --chunk-depth "$CHUNK_DEPTH" \
    2>&1 | tee "$OUTDIR/parallel-c2.log"

"$PY" - "$OUTDIR" <<'PY'
import json, os, sys
out = sys.argv[1]
runs = []
for fn, prefix in (("parallel-run0.json", "run0"), ("parallel-run100.json", "run100")):
    path = os.path.join(out, fn)
    if not os.path.exists(path):
        print(f"WARN: no {fn}")
        continue
    for r in json.load(open(path, encoding="utf-8"))["runs"]:
        label = r.pop("label")
        runs.append({"label": f"{prefix}-{label}", **r})
solo = [r["agg"] for r in runs if r["label"].endswith(("solo-1", "solo-2"))]
par = [r["agg"] for r in runs if r["label"].endswith(("par-1", "par-2", "par-3"))]
mean = lambda v: sum(v) / len(v) if v else None
summary = {"solo": solo, "solo_mean_tps": mean(solo),
           "c2": par, "c2_mean_tps": mean(par)}
json.dump({"runs": runs, "summary": summary},
          open(os.path.join(out, "parallel.json"), "w", encoding="utf-8"), indent=1)
print("== parallel summary:", summary)
PY

echo "== parallel done: $OUTDIR/parallel*.log $OUTDIR/parallel.json"
