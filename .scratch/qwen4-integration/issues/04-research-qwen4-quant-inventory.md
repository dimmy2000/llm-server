# Research: инвентаризация артефактов Qwen4-35B-A3B

Status: resolved
Type: research
Blocked by:

## Question

(AFK, research-субагент) Полный список скачиваемых артефактов
Qwen4-35B-A3B и их соответствие классам NVFP4 / Q4 / Q6 / Q8 — входные данные
для решения по скачиванию (тикет 05).

Конкретно:

1. **unsloth/Qwen4-35B-A3B-GGUF** (Dynamic v3.1): полный список файлов
   HF API (`/api/models/unsloth/Qwen4-35B-A3B-GGUF?expand[]=siblings` +
   LFS-размеры) — имя, квант, размер, SHA-256 (LFSD pointer / API), URL.
   Что входит в квант (MTP вшит; engram — отдельный файл? «both files» в
   unsloth-гайде — раскопать, что это два файла), vision-проектор — отдельный
   файл (какой, размер).
2. **NVFP4**: unsloth заявляет поддержку NVFP4 — где лежат NVFP4-артефакты
   Qwen4 (unsloth-репо? NVIDIA? official Qwen?), файлы/размеры/SHA-256;
   формально ли они «NVFP4» для наших целей (GGUF NVFP4 vs safetensors
   NVFP4 — что принимают basalt/strata/llama.cpp — пересечь с тикетами 01–03).
3. **Official Qwen/Qwen4-35B-A3B**: safetensors — размеры файлов (только
   метаданные, скачивать не нужно), лицензия, что ещё в репо (tokenizer,
   tokenizer-compat, README-tokenizer.md — зафиксировать для следующей карты).
4. **Соответствие классам**: таблица класс → конкретные файлы (NVFP4, Q4
   (UD-IQ4_XS / UD-Q4_K_XL — что у unsloth для 16–24 ГиБ устройств), Q6,
   Q8), размеры, оценка влезания в 2×16 ГиБ VRAM + 59 ГиБ RAM (engram
   offload в расчёт).
5. **Источники скачивания**: HF API endpoints / `hf download`-команды для
   каждого файла, скорость-лимиты не важны — только URL+SHA.

Скачать модельные файлы НЕ нужно — только метаданные (API/страницы HF, GitHub).

Resolved when: находки — `research/04-qwen4-quant-inventory.md` с таблицей
«файл | класс | размер | SHA-256 | URL | движки-потребители», достаточной для
выбора списка скачивания в тикете 05.

## Answer

Полный инвентарь собран (только метаданные): unsloth/Qwen4-35B-A3B-GGUF — 50 LFS-файлов
с SHA-256 (из LFS pointer-файлов, сверено с API); каждый квант = 2 файла (веса+вшитый
MTP + engram-таблица IQ4_NL/Q5_1/Q8_0 11,5/15,4/21,8 GB, «both files» = это; таблица
дублируется побайтово внутри класса — скачивать один на класс + `engram/`-папку для
`--ple`/swap); vision = `mmproj-{BF16,F16,F32}.gguf`. NVFP4-артефакты — только у
третьих лиц (local-inference-lab 45,6 GB, RadixArk 46,9 GB; NVIDIA Model Optimizer
MIXED_PRECISION: NVFP4 experts + FP8/MXFP8 + FP8 PLE), формально это **safetensors**,
не GGUF; потребители vLLM-класс, для basalt/strata — ожидание 01–02. Official
Qwen/Qwen4-35B-A3B: 33 шарда 113,6 GB, apache-2.0, tiktoken-токенайзер +
tokenizer-compat (зафиксировано); есть official FP8 60,2 GB. По 32 GB VRAM + 59 GB
RAM (engram в RAM): Q4 (32,0/36,2 GB) влезает с запасом, Q6 (50,9/52,2) — влезает с
узким VRAM-запасом, Q8 (60,0/62,3) — только с ~8–10 GB весов в RAM.
Находки: [research/04-qwen4-quant-inventory.md](../research/04-qwen4-quant-inventory.md)

Status: resolved
