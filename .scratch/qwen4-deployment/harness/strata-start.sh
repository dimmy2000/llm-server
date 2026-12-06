#!/usr/bin/env bash
# Запуск Strata 0.2.28 (Qwen4) standalone из хост-дерева (~/qwen4-build/strata-run).
#   ./strata-start.sh <balanced|ultra|gguf-q4|gguf-q6> [port]
# .strata-паки идут через exe strata-q4-lite (одна карта), GGUF — через
# strata-q4 (geometry q4_lite) + --layer-split auto (две карты).
set -euo pipefail
WHICH="${1:?usage: strata-start.sh <balanced|ultra|gguf-q4|gguf-q6> [port]}"
PORT="${2:-8092}"
TREE="${STRATA_TREE:-$HOME/qwen4-build/strata-run}"
LOGDIR="${LOGDIR:-$HOME/qwen4-build/logs}"
mkdir -p "$LOGDIR"
MODELS=/opt/models/Qwen4-35B-A3B-Strata
GGUF=/opt/models/Qwen4-35B-A3B-GGUF
CFG="$HOME/qwen4-build/strata-qwen4-$WHICH.json"

case "$WHICH" in
  balanced|ultra)
      PACK="$MODELS/Qwen4-35B-A3B-$( [ "$WHICH" = balanced ] && echo Balanced || echo Ultra ).strata"
      cat >"$CFG" <<EOF
{
  "exe": "$TREE/engine/strata-q4-lite",
  "args": ["--model","$PACK","--ple-gguf","$MODELS/Qwen4-35B-A3B-PLE-Q4.gguf",
           "--max-ctx","262144","--kv","int8","--device","0","--ple-io","auto",
           "--vram-reserve-mib","2048","--chunk","2048"],
  "cwd": "$TREE", "tokenizer": "$TREE/tokenizers/qwen4/tokenizer",
  "model_name": "qwen4-strata-$WHICH", "log": "$LOGDIR/strata-qwen4-$WHICH.log",
  "lib_dirs": ["/usr/local/cuda-13.3/bin","/usr/local/cuda-13.3/lib64"],
  "port": $PORT, "gpu": [0], "gpus_asked": false, "gpu_order": "as_given",
  "draft_vocab": "cyrillic", "env": {}, "host": "0.0.0.0"
}
EOF
      ;;
  gguf-q4|gguf-q6)
      Q=$([ "$WHICH" = gguf-q4 ] && echo UD-Q4_K_XL || echo UD-Q6_K_XL)
      PLE=$([ "$WHICH" = gguf-q4 ] && echo IQ4_NL || echo Q8_0)
      cat >"$CFG" <<EOF
{
  "exe": "$TREE/engine/strata-q4",
  "args": ["--native","$GGUF/$Q/Qwen4-35B-A3B-$Q-00001-of-00002.gguf",
           "--native-dense-gguf","$GGUF/$Q/Qwen4-35B-A3B-$Q-00001-of-00002.gguf",
           "--ple-gguf","$GGUF/engram/Qwen4-35B-A3B-engram-$PLE.gguf_file",
           "--max-ctx","262144","--kv","int8","--gpu","0,1","--layer-split","auto",
           "--vram-reserve-mib","1024","--chunk","2048"],
  "cwd": "$TREE", "tokenizer": "$TREE/tokenizers/qwen4/tokenizer",
  "model_name": "qwen4-strata-$WHICH", "log": "$LOGDIR/strata-qwen4-$WHICH.log",
  "lib_dirs": ["/usr/local/cuda-13.3/bin","/usr/local/cuda-13.3/lib64"],
  "port": $PORT, "gpu": [0,1], "gpus_asked": true, "layer_split": "auto",
  "gpu_order": "as_given", "draft_vocab": "cyrillic", "env": {}, "host": "0.0.0.0"
}
EOF
      ;;
  *) echo "unknown: $WHICH" >&2; exit 2;;
esac

cd "$TREE"
export LD_LIBRARY_PATH=/usr/local/cuda-13.3/lib64
# page-locked эксперты и PLE: на хосте RLIMIT_MEMLOCK по умолчанию 8 МиБ
# (в контейнере compose стоит ulimit memlock=-1). Поднимаем через prlimit,
# возвращая процесс тому же пользователю через setpriv.
LAUNCH=()
if [ "$(ulimit -l)" != "unlimited" ] && sudo -n true 2>/dev/null; then
    LAUNCH=(sudo -n prlimit --memlock=unlimited -- setpriv
            --reuid="$(id -u)" --regid="$(id -g)" --init-groups env
            HOME="$HOME" LD_LIBRARY_PATH="$LD_LIBRARY_PATH")
fi
setsid nohup "${LAUNCH[@]}" .venv/bin/python serve/server.py --engine strata \
    --config "$CFG" --port "$PORT" >"$LOGDIR/strata-qwen4-$WHICH.out" 2>&1 </dev/null &
echo $! >"$HOME/qwen4-build/strata-$WHICH.pid"
echo "strata $WHICH pid $(cat "$HOME/qwen4-build/strata-$WHICH.pid") :$PORT cfg $CFG"
echo "health: until curl -sf http://127.0.0.1:$PORT/health; do sleep 2; done"