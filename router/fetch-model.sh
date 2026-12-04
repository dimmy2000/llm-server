#!/usr/bin/env bash
# Скачивает рекомендованный разработчиком capy-flash артефакт Qwen3.8-27B
# (NVFP4 QUASAR-QAT + DFlash2-драфтер) и проверяет SHA-256.
#
#   ./router/fetch-model.sh [каталог-назначения]
#
# Каталог по умолчанию — /opt/models/Qwen3.8-27B-QUASAR-QAT-nvfp4-NInfer,
# путь внутри контейнера —
# /models/Qwen3.8-27B-QUASAR-QAT-nvfp4-NInfer/qwen3_8_27b_quasar_nvfp4_dflash2.ninfer
# (см. router/config.d/20-ninfer.yaml). Нужно ~20 ГиБ свободного места.
#
# Артефакт — Feyd89/Qwen3.8-27B-QUASAR-QAT-nvfp4-NInfer (model card в
# upstream capy-flash, model-cards/Qwen3.8-27B-QUASAR-QAT-nvfp4-NInfer):
# 17.0 GiB весов вместо 20.9 у официального NVFP4, качество в пределах шума;
# файл с DFlash2-драфтером — тот, что скачивает `install.sh --model 27b`.
# Требует capy-flash v0.16.x (движок в router/Dockerfile — v0.16.11).
#
# Контрольная сумма зафиксирована из SHA256SUMS в репозитории артефакта.

set -euo pipefail

REPO='Feyd89/Qwen3.8-27B-QUASAR-QAT-nvfp4-NInfer'
FILE='qwen3_8_27b_quasar_nvfp4_dflash2.ninfer'
SHA256='98dbe62871101073cd4163e8286710dd0819216d971fa60d7c32e05ca51d58bf'
DEST="${1:-/opt/models/Qwen3.8-27B-QUASAR-QAT-nvfp4-NInfer}"

mkdir -p "$DEST"
target="$DEST/$FILE"

if [[ -f "$target" ]] && echo "$SHA256  $target" | sha256sum -c - >/dev/null 2>&1; then
    echo "Артефакт уже на месте и контрольная сумма совпадает: $target"
    exit 0
fi

if command -v hf >/dev/null 2>&1; then
    hf download "$REPO" "$FILE" --local-dir "$DEST"
else
    echo "hf CLI не найден, используется curl (докачка поддерживается)."
    curl -fL -C - -o "$target" \
        "https://huggingface.co/$REPO/resolve/main/$FILE"
fi

echo "$SHA256  $target" | sha256sum -c -
echo "Готово: $target"
