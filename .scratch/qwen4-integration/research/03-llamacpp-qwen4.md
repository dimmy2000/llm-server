# Research: Qwen4-35B-A3B в llama.cpp (fallback)

## Вопрос

С какой версии llama.cpp поддерживается Qwen4-35B-A3B, как собрать/запустить
под наш стек (2× RTX 5070 Ti 16 ГиБ sm_120, 59 ГиБ RAM, CUDA 13.3 runtime),
какие кванты unsloth Dynamic v3.1 влезут; зафиксировать CUDA-факт.

## Находки

### 1. Версия и поддержка

1. unsloth-док: «Qwen4 support is in mainline llama.cpp from
   ggml-org/llama.cpp#33626 onwards, so build the latest `master`»
   (unsloth.ai/docs/models/qwen4.md, раздел Run Qwen4 in llama.cpp).
2. #33626 merged: коммит `74e7f44650e264c311e777cd894e24f9847dc050`
   «model: qwen4 (#33626)» от 2026-12-03. Проверено `git merge-base
   --is-ancestor 74e7f4465 HEAD` — в локальном клоне (и в старом пине
   b11707+2, и в новом). Локальный `../llama.cpp` обновлён `git pull
   --ff-only`: **b11707-2-g62318cd57 → b13006-6-g4066b9d40**
   (`4066b9d40 llama : place Gemma 4 assistant attention heads … (#33659)`).
3. Архитектура в коде — `LLM_ARCH_QWEN4EXP`, arch id `qwen4exp`
   (src/llama-arch.cpp:50, src/llama-arch.h:54). Конверсия HF:
   `Qwen4MoeForCausalLM`/`Qwen4ForConditionalGeneration` (+ Exp-варианты) →
   `qwen4exp` (conversion/__init__.py:310-315). Модель —
   src/models/qwen4exp.cpp; инстанциация в src/llama-model.cpp:385
   (`return new llama_model_qwen4exp(params);`).
4. Поддерживаемые фичи (всё в `src/models/qwen4exp.cpp`, если не указано):
   - **linear attention (Gated DeltaNet)**: `llm_build_delta_net_base`
     (стр. 461), `state_predelta`/`q_conv_predelta` (1169-1212);
     rollback-путь: src/llama-context.cpp:193 «delta-net rollback …
     LLM_ARCH_QWEN4EXP».
   - **sparse attention (QSA)**: «QSA pools the indexer keys of blocks of
     compress_ratio cells» (стр. 64); индексер-кэш:
     src/llama-memory-hybrid-idx.h:14 «a third cache with one indexer key per
     token, for block-sparse attention (qwen4exp QSA)».
   - **MoE**: `build_moe_ffn` (1243-1244) + shared expert
     «as in the Qwen3Next reference» (1257, 1278).
   - **engram / PLE n-gram**: ключи `LLM_KV_PLE_*` (86-139), тензор
     `per_layer_token_embd.weight` (208-210); «PLE» = per-layer embedding,
     таблица bigram/trigram на 20B параметров.
   - **MTP**: `nf.mtp` (184); «qwen4exp: the MTP block collapses its
     hyper-connection streams with its own mixer» (src/llama-model.h:255);
     `LLAMA_CONTEXT_TYPE_MTP` (src/llama-model.cpp:3481).
   - **vision**: проектор — отдельный mmproj-файл, грузится через общий
     clip-механизм (src/models/clip.cpp; `mmproj`-параметры в
     src/llama.cpp, common/arg.cpp); в qwen4exp.cpp vision-тензоров нет —
     проектор идёт отдельным GGUF.
5. Build: `cmake -DGGML_CUDA=ON` (+ `GGML_NATIVE=OFF` для «all GPUs»,
   docs/build.md:215-221). Архитектура sm_120: CMake сам добавляет
   `120a-real` при `CUDAToolkit_VERSION >= 12.8`
   (ggml/src/ggml-cuda/CMakeLists.txt:54-65; комментарий «120 == Blackwell,
   needs CUDA v12.8, FP4 tensor cores»). Для явного указания —
   `CMAKE_CUDA_ARCHITECTURES=120` (в нашем старом стеке уже использовалось
   `CUDA_ARCHITECTURES=120` — llm-server AGENTS.md:68).

### 2. Запуск

1. Флаги unsloth-гайда:
   `llama-server -hf unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_XL --load-mode mmap
   --lazy-mode on -ot per_layer_token_embd=CPU --temp 1.0 --top-p 0.95
   --top-k 20 --min-p 0.0` (thinking; non-thinking — `--reasoning off` +
   `--presence-penalty 1.5`).
2. «Оба файла» кванта: каждый квант = `00001-of-00002.gguf` (весы без
   engram) + `00002-of-00002.gguf` (engram-таблица, ~11.5 GB — отдельный
   GGUF-shard). «-hf downloads the quant (both files) and the vision
   projector» (unsloth-док). Vision-проектор — отдельный файл:
   `mmproj-BF16.gguf` (902 822 144 B), `mmproj-F16.gguf` (899 283 200 B),
   `mmproj-F32.gguf` (1 786 304 768 B) — HF API (unsloth/Qwen4-35B-A3B-GGUF).
   Своя замена engram-точности: `--ple <engram-файл>` + exclude второго
   файла — `--ple` есть алиас shard-механики: common/arg.cpp:3052
   («extra GGUF shards for the model … --ple is an alias for --shard»).
3. Engram на SSD: `--lazy-mode on` = «on-demand reading of certain tensors,
   for example per-layer embeddings … on: read the rows of such tensors from
   disk on demand instead of keeping them resident (requires mmap)»
   (common/arg.cpp:2697-2703). Специальных требований к диску нет — обычный
   файл + page cache, чтение строк таблицы по требованию. `auto` уже включает
   ленивое чтение для тензоров > 4 ГиБ; явное `on` — как в гайде.
4. MTP / speculative decoding: head MTP встроен в квант, «no separate MTP
   file and no `-md` flag» (unsloth-док). Флаги: `--spec-type draft-mtp
   --spec-draft-n-max 2` — тип `draft-mtp` подтверждён (common/speculative.cpp:76,
   реализация `common_speculative_impl_draft_mtp`, стр. 1925+),
   `--spec-draft-n-max` — common/arg.cpp:4223. Unsloth: «Draft depth 2 is the
   recommended default», ~1.3x decode (таблицы RTX 5090 / M5 Max / RTX Spark).
5. Под 2×16 ГиБ:
   - Сплит по GPU: `-sm/--split-mode layer` (дефолт) — «split layers and KV
     across GPUs (pipelined)» (common/arg.cpp:2815-2824); варианты
     `none|layer|row|tensor`.
   - MoE-кэш: `--moe-cache-mib N` (common/arg.cpp:2764) — по unsloth-таблице
     при 16 ГиБ VRAM decode 127 t/s с кэшем против 70 t/s без (2x).
   - KV-cache: FP8 **не поддерживается** для qwen4exp — src/llama-context.cpp:4555:
     «FP8 cache is not supported for architecture '%s'» (в списке
     `LLM_ARCH_QWEN4EXP`) → KV F16/BF16.
   - MTP-контекст: отдельный ctx-тип (`LLAMA_CONTEXT_TYPE_MTP`,
     src/llama-model.cpp:3481) — drafter строит свой контекст.

### 3. CUDA (факт для следующей карты, не решение)

- CUDA 13.4 в release-сборках ggml-org: `6ad1af560` «ci : Upgrade CUDA to
  13.4 for Ubuntu CUDA Release Builds (#29202)» (2026-09-21);
  `git describe --contains` → b11071, т.е. уже в нашем старом пине b11706/b11707+2.
- Текущий master (b13006-6, после pull): `3ed7284f2` «ci : bump CUDA 13
  release builds to 13.5 (#31788)» (2026-11-06), `git describe --contains` →
  b12169 — бамп на 13.5 есть только в новом master, в старом пине его нет.
- Исходник ggml-cuda жёсткой зависимости от 13.x не требует: единственные
  CMake-гварды — `CUDAToolkit_VERSION < 13` (список виртуальных арх. 50/61/70,
  стр. 44), `>= 11.8/12.8/12.9` (добавление арх. 89/90, 120a, 103/121a и
  `-compress-mode`, стр. 48-68, 202). Для sm_120 достаточно toolkit ≥ 12.8.
- Наш стек: образ `server-cuda13-b10438` несёт `/usr/local/cuda-13.3/lib64` —
  CUDA 13.3 runtime-библиотеки (llm-server AGENTS.md:44-45, 68-71).
- **Факт**: локальная сборка master-HEAD (b13006-6) возможна на CUDA 13.3
  (toolkit-гварды не выше); официальные release-сборки ggml-org ушли на
  13.4 (с b11071) и 13.5 (с b12169) — вопрос build-варианта (собираем сами
  на 13.3 vs обновляем toolkit/runtime в образе) — для следующей карты.

### 4. Кванты (unsloth Dynamic v3.1, размеры — HF API)

1. Список квантов (21 UD-квант + BF16, по 2 файла, HF API
   `unsloth/Qwen4-35B-A3B-GGUF`, sizes в байтах; 2-й файл = engram):
   - 2-бит UD-IQ2_* / UD-Q2_K_XL: файл 1 = 11.9-16.2 GB, engram 11.52 GB;
   - 3-бит UD-IQ3_* / UD-Q3_K_XL: 17.2-19.4 GB + 11.52 GB;
   - 4-бит UD-IQ4_XS / UD-IQ4_NL / UD-Q4_K_S / UD-Q4_K_M / UD-Q4_K_XL:
     20.5-24.7 GB + 11.52 GB (напр. UD-Q4_K_XL: 24 719 106 144 +
     11 520 258 240 = 36.2 GB);
   - 5-бит UD-Q5_K_S/M/XL: 25.9-27.8 GB + 15.36 GB (Q5_1-engram);
   - 6-бит UD-Q6_K / UD-Q6_K_XL: 29.2-30.5 GB + 21.76 GB (Q8_0-engram);
   - 8-бит UD-Q8_K_XL: 40.5 GB + 21.76 GB = 62.3 GB.
   - Отдельно `engram/`: BF16 40.96 GB, Q8_0 21.76, Q5_1 15.36, IQ4_NL
     11.52 (пересечение с табл. unsloth: совпадает).
2. Unsloth-таблица (RAM+VRAM суммарно, с engram): 1-бит 10-11, 2-бит 12-16,
   3-бит 17-19, **4-бит 21-25**, 5-бит 26-28, **6-бит 29-31**, 8-бит 41 GB;
   «Unsloth automatically moves it [engram] in SSD to save over 30% of RAM
   and VRAM usage» (unsloth-док).
3. Влезание в 2×16 ГиБ VRAM + 59 ГиБ RAM (91 ГиБ суммарно), engram на SSD:
   - **4-бит** (UD-IQ4_XS…UD-Q4_K_XL, весы 20.5-24.7 GB + KV): свободно —
     основной кандидат (дефолт гайда — UD-Q4_K_XL; «start with 4-bit … on
     24 GB devices», у нас 32 VRAM + 59 RAM);
   - **5-бит** (UD-Q5_K_*): весы 25.9-27.8 GB — влезает;
   - **6-бит** (UD-Q6_K/XL): весы 29.2-30.5 GB — влезает, верхняя граница
     с запасом под KV;
   - **8-бит** UD-Q8_K_XL: весы 40.5 GB — в 59 ГиБ RAM не влезает один,
     только с вытеснением части весов в 32 ГиБ VRAM + engram на SSD; при
     RAM-гейтах прод-стека (46/36 ГиБ, map.md) — не проходит/впритык →
     потолок.
   - Точный список Dynamic v3.1-артефактов под все движки — тикет 04
     (research/04-qwen4-quant-inventory.md на момент написания ещё не
     создан — ожидание 04; здесь — оценка по unsloth-таблице и HF API).

## Вывод

Qwen4-35B-A3B запускается в **llama.cpp master ≥ 74e7f4465 (#33626,
2026-12-03; локально b13006-6-g4066b9d40)** сборкой `cmake -DGGML_CUDA=ON`
(sm_120 → `120a-real` автоматически при toolkit ≥ 12.8). Запуск:
`llama-server -hf unsloth/Qwen4-35B-A3B-GGUF:<quant> --mmproj mmproj-BF16.gguf
--load-mode mmap --lazy-mode on -ot per_layer_token_embd=CPU` + опционально
`-sm layer --moe-cache-mib N --spec-type draft-mtp --spec-draft-n-max 2`
(KV — F16/BF16, FP8 для qwen4exp не поддерживается). Влезает: **4-бит
UD-IQ4_XS…UD-Q4_K_XL (20.5-24.7 GB весов, 32-36.2 GB с engram) и 6-бит
UD-Q6_K/XL (29.2-30.5 GB, 50.9-52.2 GB с engram)** в 2×16 ГиБ VRAM + 59 ГиБ
RAM с engram на SSD; 5-бит UD-Q5_K_* — тоже влезает; 8-бит UD-Q8_K_XL
(40.5 GB) — потолок, только с разливом по VRAM и без RAM-гейтов.
CUDA-факт: release-сборки ggml-org на CUDA 13.4 (с b11071, #29202) → 13.5
(с b12169, #31788); в нашем образе CUDA 13.3 runtime — build-вариант
решается в следующей карте.

## Источники

- https://unsloth.ai/docs/models/qwen4.md (unsloth-док, обновл. 2026-12-04)
- https://github.com/ggml-org/llama.cpp/pull/33626 → коммит 74e7f44650
  («model: qwen4», 2026-12-03); локальный клон b13006-6-g4066b9d40
- src/llama-arch.cpp:50, src/llama-arch.h:54, src/models/qwen4exp.cpp
  (461, 64, 1243-1281, 86-139, 184, 208-210), src/llama-model.h:255,
  src/llama-model.cpp:3481, src/llama-context.cpp:193, 4555,
  src/llama-memory-hybrid-idx.h:14, conversion/__init__.py:310-315
- common/arg.cpp: 2678 (-lm), 2697 (-lzm), 2764 (--moe-cache-mib),
  2815 (-sm), 3052 (--ple), 4223 (--spec-draft-n-max), 4357 (--spec-type);
  common/speculative.cpp:76, 1925
- ggml/src/ggml-cuda/CMakeLists.txt:44-68, 202; docs/build.md:173-221
- коммиты 6ad1af560 (#29202), 3ed7284f2 (#31788) — `git describe --contains`
  → b11071 / b12169
- HF API: https://huggingface.co/api/models/unsloth/Qwen4-35B-A3B-GGUF
  (tree, recursive; sizes в байтах, 2026-12-05)
- llm-server AGENTS.md:44-45, 68-71 (CUDA 13.3 в образе server-cuda13-b10438)
