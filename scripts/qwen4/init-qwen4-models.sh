#!/usr/bin/env bash
# Подготовка прод-артефактов Qwen4 в /opt/models (идемпотентно):
#  - trunk-view UD-Q6_K_XL + pack-q6 (Strata GGUF-путь) в prepared/;
#  - engram Q8_0 уже скачан (engram/Qwen4-35B-A3B-engram-Q8_0.gguf_file).
# Запуск: ./init-qwen4-models.sh [--force]
set -euo pipefail
GGUF=/opt/models/Qwen4-35B-A3B-GGUF
TOOLS="${TOOLS:-$HOME/qwen4-build/strata-run/tools}"
PY="${PY:-$HOME/qwen4-build/strata-run/.venv/bin/python}"
FORCE="${1:-}"
mkdir -p "$GGUF/prepared"
if [[ -f "$GGUF/prepared/trunk40-q6.gguf" && "$FORCE" != "--force" ]]; then
    echo "have trunk40-q6.gguf"
else
    "$PY" "$TOOLS/qwen4_split_gguf.py" --gguf \
        "$GGUF/UD-Q6_K_XL/Qwen4-35B-A3B-UD-Q6_K_XL-00001-of-00002.gguf" \
        --out "$GGUF/prepared/trunk40-q6.gguf"
fi
if [[ -d "$GGUF/prepared/pack-q6" && "$FORCE" != "--force" ]]; then
    echo "have pack-q6"
else
    "$PY" "$TOOLS/iq_pack.py" --gguf "$GGUF/prepared/trunk40-q6.gguf" \
        --out "$GGUF/prepared/pack-q6" --compat-bf16
fi
echo "done: $GGUF/prepared/{trunk40-q6.gguf,pack-q6}"
