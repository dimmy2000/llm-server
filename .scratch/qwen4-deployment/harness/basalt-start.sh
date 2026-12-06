#!/usr/bin/env bash
# Запуск basalt (Qwen4) standalone на хосте, вне llama-swap.
#   ./basalt-start.sh [port] [max_context] [max_running]
# Дерево: $BASALT_TREE (по умолчанию ~/qwen4-build/basalt-run).
# Логи: $LOG (~/qwen4-build/logs/basalt.log) + engine.log в HOME/.cache.
set -euo pipefail
PORT="${1:-8091}"
CTX="${2:-262144}"
RUNNING="${3:-1}"
TREE="${BASALT_TREE:-$HOME/qwen4-build/basalt-run}"
LOG="${LOG:-$HOME/qwen4-build/logs/basalt.log}"
mkdir -p "$(dirname "$LOG")"
if curl -fsS "http://127.0.0.1:$PORT/health" >/dev/null 2>&1; then
    echo "already listening on :$PORT"; exit 0
fi
cd "$TREE"
export LD_LIBRARY_PATH=/usr/local/cuda-13.3/lib64
nohup env HOME="$HOME" LD_LIBRARY_PATH="$LD_LIBRARY_PATH" \
    "$TREE/bin/basalt" serve \
    /opt/models/Qwen4-35B-A3B-Basalt/Qwen4-35B-A3B-NVFP4.basalt \
    --gpu 0 --kv int8 --max-context "$CTX" --vision dynamic \
    --alias qwen4-basalt --host 127.0.0.1 --port "$PORT" --max-running "$RUNNING" \
    >>"$LOG" 2>&1 &
echo $! >"$TREE/basalt.pid"
echo "basalt pid $(cat "$TREE/basalt.pid") :$PORT ctx=$CTX; log $LOG"