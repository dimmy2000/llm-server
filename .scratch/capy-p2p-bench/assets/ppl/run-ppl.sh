#!/usr/bin/env bash
# Quality smoke for the p2p A/B. Byte-identical between run-off and run-on.
# Usage: run-ppl.sh off|on
# Stops the router container to free VRAM, scores both fixed corpora with the
# same artifact/flags as the 2026-10-10 p2p-5070ti/05 smoke, then restarts the
# router (trap) so the bench engine is resident again.
set -uo pipefail
TAG="${1:?usage: run-ppl.sh off|on}"
D="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ROOT="/home/dimmy/projects/00 infra/llm-server"
OUT="$D/out-$TAG"
mkdir -p "$OUT/railway" "$OUT/llamacpp"
LOG="$D/ppl-$TAG.log"
exec > >(tee -a "$LOG") 2>&1

MODEL=/models/Qwen3.8-27B-QUASAR-QAT-nvfp4-NInfer/qwen3_8_27b_quasar_nvfp4_dflash2.ninfer
IMAGE=llm-server/router:v265-capy0.16.11-strata1
COMMON=(--context 32768 --stride 2048 --prefill-chunk 1024
        --tp 2 --devices 0,1 --kv-dtype nvfp4 --embedding-host)

echo "=== ppl $TAG start $(date -u '+%Y-%m-%dT%H:%M:%SZ') ==="
echo "model  $MODEL"
sha256sum "$D"/corpus/*
nvidia-smi --query-gpu=index,memory.free --format=csv,noheader

cd "$ROOT"
docker compose stop llama-swap
trap 'cd "$ROOT"; docker compose start llama-swap; echo "router restarted $(date -u +%Y-%m-%dT%H:%M:%SZ)"' EXIT

run() {
  local corpus="$1" name="$2"
  echo "=== $name $corpus $(date -u '+%Y-%m-%dT%H:%M:%SZ') ==="
  docker run --rm --gpus all \
    --entrypoint /opt/ninfer/bin/ninfer-perplexity \
    --ulimit memlock=-1:-1 \
    -e LD_LIBRARY_PATH=/opt/ninfer/lib \
    -e NVIDIA_VISIBLE_DEVICES=all \
    -e NVIDIA_DRIVER_CAPABILITIES=compute,utility \
    -v /opt/models:/models:ro \
    -v "$D/corpus:/work:ro" \
    -v "$OUT/$name:/work-out" \
    "$IMAGE" "$MODEL" \
      --text "/work/$corpus" "${COMMON[@]}" --output /work-out \
    > "$OUT/$name.stdout" 2>&1
  echo $? > "$OUT/$name.exit"
  echo "exit=$(cat "$OUT/$name.exit")"
}

run railway-30k.txt railway
run corpus-llamacpp.md llamacpp

echo "=== ppl $TAG end $(date -u '+%Y-%m-%dT%H:%M:%SZ') ==="
