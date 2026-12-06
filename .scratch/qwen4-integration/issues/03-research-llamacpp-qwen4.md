# Research: Qwen4-35B-A3B в llama.cpp (fallback)

Status: resolved
Type: research
Blocked by:

## Question

(AFK, research-субагент) Fallback-путь: с какой версии llama.cpp
поддерживается Qwen4-35B-A3B, как его собрать/запустить под наш стек и какие
квантизации влезут в 2×16 ГиБ VRAM + 59 ГиБ RAM.

Конкретно:

1. **Версия**: unsloth-док указывает «mainline с
   ggml-org/llama.cpp#33626+». Проверить по локальному клону `../llama.cpp`
   (master, b11707+2, read-only — pull --ff-only допустим, если отстал):
   merged ли #33626 (commit/PR), поддержка `qwen4_moe` в ggml (linear
   attention, sparse attention, MoE, engram/n-gram, MTP, vision), какие
   build-флаги нужны (CUDA; CUDA_ARCHITECTURES=120).
2. **Запуск**: по unsloth-гайду `llama-server -hf unsloth/Qwen4-35B-A3B-GGUF:<quant>
   --load-mode mmap --lazy-mode on -ot per_layer_token_embd=CPU` — что такое
   «оба файла» кванта и vision-проектор (отдельные файлы?), engram на SSD
   (mmap/lazy/per_layer_token_embd=CPU) — требования к диску и I/O, MTP
   (speculative decoding — включён, флаг?), рекомендованные флаги под
   2×16 ГиB (layer split, moe offload, KV-cache dtype) — из дота, issues
   llama.cpp, unsloth-гайда.
3. **CUDA runtime**: локальный клон b11707+2 — ggml-org с b11706 перешёл на
   CUDA 13.4 (AGENTS.md), у нас в образе CUDA 13.3 runtime-библиотеки.
   Зафиксировать как факт для следующей карты (какой build-вариант
   потребуется), не решать.
4. **Квантизации**: из списка unsloth Dynamic v3.1 (пересечь с тикетом 04)
   какие укладываются в наше железо (unsloth-таблица: 4-бит = 21–25 ГиБ
   RAM+VRAM суммарно, engram offload в SSD экономит ~30 %).

Resolved when: находки — `research/03-llamacpp-qwen4.md`, ответ — «запускается
на версии X с флагами Y, кванты Z влезają (какие, размеры)» + зафиксированный
CUDA-факт.

## Answer

llama.cpp master ≥ `74e7f4465` (#33626 «model: qwen4», 2026-12-03; локально
b13006-6-g4066b9d40, `git pull --ff-only` выполнен) поддерживает Qwen4
(arch `qwen4exp`: Gated DeltaNet, QSA sparse attention, MoE+shared expert,
engram/PLE, MTP, vision-проектор отдельным mmproj-файлом). Сборка
`cmake -DGGML_CUDA=ON` (sm_120 → `120a-real` авто при toolkit ≥ 12.8);
запуск `llama-server -hf unsloth/Qwen4-35B-A3B-GGUF:<quant> --mmproj
mmproj-BF16.gguf --load-mode mmap --lazy-mode on -ot per_layer_token_embd=CPU`
(+ `-sm layer --moe-cache-mib N --spec-type draft-mtp --spec-draft-n-max 2`;
KV F16/BF16 — FP8 для qwen4exp не поддерживается). Кванты, влезая в 2×16 ГиБ
VRAM + 59 ГиБ RAM с engram на SSD: 4-бит UD-IQ4_XS…UD-Q4_K_XL (20.5-24.7 GB
весов, 32-36.2 GB с engram) и 6-бит UD-Q6_K/XL (29.2-30.5 GB, 50.9-52.2 GB с
engram); 5-бит UD-Q5_K_* — влезает; 8-бит UD-Q8_K_XL (40.5 GB) — потолок
(только с разливом по VRAM, при RAM-гейтах прод-стека не проходит).
CUDA-факт (для следующей карты): release-сборки ggml-org на CUDA 13.4 (с
b11071, #29202) → 13.5 (с b12169, #31788); наш образ несёт CUDA 13.3 runtime.
Подробности и цитаты — `research/03-llamacpp-qwen4.md`.
