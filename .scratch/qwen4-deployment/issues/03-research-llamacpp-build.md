# Research: сборка и запуск llama.cpp с Qwen4 в нашем образе

Status: resolved
Type: research
Blocked by:

## Question

(AFK, research-субагент) Как вернуть **llama.cpp** в router-образ
(`router/Dockerfile`, Ubuntu 26.04 runtime, CUDA 13.3 runtime-библиотеки) с
поддержкой Qwen4-35B-A3B и запустить standalone на `127.0.0.1:<port>` для
замеров?

Конкретно:

1. **Версия и сборка.** Актуальный `ggml-org/llama.cpp` master (Qwen4 с
   #33626+): точный commit. Сборка `cmake -DGGML_CUDA=ON` на CUDA 13.3 или
   требуется обновить runtime/toolkit до 13.4/13.5? `CMAKE_CUDA_ARCHITECTURES=120`
   (sm_120). Зависимости рантайма (libgomp, libssl, libcurl, libatomic),
   размер бинарников. Эскиз стадии в `router/Dockerfile`.
2. **Запуск Qwen4.** Точная команда `llama-server` с нашими файлами:
   `--load-mode mmap --lazy-mode on -ot per_layer_token_embd=CPU`,
   `--mmproj mmproj-BF16.gguf`, engram-таблица (`--ple`/shard-имена
   `00002-of-00002` — как правильно подключить скачанные
   `engram/*.gguf_file`), `--spec-type draft-mtp --spec-draft-n-max 2`,
   `-sm layer`, `--moe-cache-mib`, `-ngl`, KV F16/BF16, `--ctx-size 262144`,
   host/port, model alias. Что обязательно, что опционально.
3. **Две карты и контекст.** Как распределяются слои/KV/эксперты на
   2×16 ГиБ; какой `--moe-cache-mib` реалистичен; укладывается ли 256K
   контекст (KV F16/BF16) и какие ограничения; поведение engram на SSD;
   красная линия GPU1.
4. **Serve-контракт.** `/v1/models`, `/v1/chat/completions`, streaming,
   `timings`/usage, reasoning (`--reasoning off`/`reasoning_effort`?), tools
   и `tool_choice` (auto/required/именованная), structured output, vision,
   ошибки невалидных значений. Что поддерживается для `qwen4exp`, а что нет.
5. **Standalone-запуск для бенча.** Команда с нашими файлами, health
   (`/health`), остановка, логи; как переключать кванты UD-Q4_K_XL /
   UD-Q6_K_XL без пересборки.
6. **Риски.** Известные баги Qwen4 в llama.cpp (issues), деградации на
   длинном контексте, MTP-приём, CJK/thinking-обрывы; что проверить в
   тикетах тестов.

Resolved when: findings — `.scratch/qwen4-deployment/research/03-llamacpp-build.md`
с точным commit, командами сборки/запуска, флагами и рисками; ответ —
«собирается так, запускается так, 256K/две карты — да/нет».

## Answer

**Да, собирается и запускается.** Детали и источники —
`.scratch/qwen4-deployment/research/03-llamacpp-build.md`.

1. **Версия.** `origin/master` на 2026-12-06 18:30 +0100 =
   `8e821c7292c94a291e9b8e8ae4b4bf0debcb0e5b` (`b13033-2-g8e821c729`); есть
   тег `b13033` (`d2706422…`) — все нужные коммиты (`74e7f4465` #33626,
   `2ed8d0971` #33698 moe-cache direct I/O, `a105b1924`/`0a069810e` MTP-фиксы,
   `db7654fe6`) в него входят. `qwen4exp` — `src/models/qwen4exp.cpp`,
   `LLM_ARCH_QWEN4EXP`.
2. **Сборка — на CUDA 13.3 можно, обновлять toolkit не нужно.** Проверено
   живьём на хосте (CUDA 13.3.73, CMake 4.5.1, gcc 15.2): смок-конфиг
   выбирает `120` → **`120a`** автоматически, гвардов > 12.9 в
   `ggml-cuda/CMakeLists.txt` нет; официальные релизы ggml-org на 13.5 — их
   выбор CI, не требование кода. Для нашей Docker-стадии
   (`nvidia/cuda:13.0.0-devel-ubuntu24.04`, как у Strata) проверен и configure,
   и полная линковка; нужны два флага: `-Wl,--allow-shlib-undefined`
   (в devel-образе нет `libcuda.so.1`) и `-DGGML_CUDA_NCCL=OFF` (иначе
   NEEDED на `libnccl.so.2`, которого в runtime нет — либо класть
   `/opt/strata/lib` в `LD_LIBRARY_PATH`). Артефакт 13.0-сборки стартует в
   нашем образе с 13.3-runtime и видит обе карты (`--list-devices`). Размер:
   `llama-server` + `lib*` = **117 MiB** (`libggml-cuda.so` 88 MiB);
   рантайм-зависимости (libssl3, libgomp, libzstd) в ubuntu:26.04 уже есть.
3. **Запуск.** `-m <shard1> --ple <engram-файл> --load-mode mmap --lazy-mode on
   -ot per_layer_token_embd=CPU --mmproj mmproj-BF16.gguf -ngl all -sm layer
   -ts 1,1 -c 262144 -ctk f16 -ctv f16 -fa on --spec-type draft-mtp
   --spec-draft-n-max 2 --moe-cache-mib ~8000 -fit off -np 1 -a <id>`
   (+`--host/--port`). `--ple` — правильный способ подключить скачанный
   engram: второй шард кванта не нужен, файл можно брать из `engram/`
   (IQ4_NL ↔ Q4_K_XL и т.д. — байт-в-байт те же таблицы).
4. **256K — да** по KV: измерено на живом инстансе — 25 KiB/токен, т.е.
   6.25 GiB f16 KV на 262144 (+0.25 GiB recurrent-state); 1M дал бы 25 GiB.
   **Две карты — да, но не «слоями»**: эксперты (16.7–33.4 GiB) в 32 ГиБ
   VRAM не влезают ни в одном кванте, поэтому рабочий режим — эксперты в
   RAM + `--moe-cache-mib` (реалистично 8000–9000, по ~4–4.5 GiB на карту),
   а карты делят attn/KV/кэш (`-sm layer`, `-ts 1,1`); GPU1 остаётся с
   ~6–7 GiB свободных при 256K — выше красной линии 512 MiB.
5. **Serve-контракт** проверен на CPU-инстансе того же бинаря: `/v1/models`
   (id = путь, пока нет `-a`), `/props` (caps шаблона, modalities), `/health`,
   стрим c usage+timings, reasoning (`low|high|xhigh`, дефолт `high`;
   `none` выключает; `medium`/`max` → 400; `off` в kwargs → **500**, баг
   #33743 — обход top-level `none`/`enable_thinking:false`), tools
   (auto/required/**named реально исполняется**; пустой аргумент — баг
   #33752), json_schema — да, tools+json_schema — 400, vision с `--mmproj`.
6. **Риски (главные):** #33673 — illegal memory access при
   `--spec-draft-n-max ≥ 2` (MTP replay + PLE); #33871 — illegal memory
   access на ~20k prefill с `-fa on` (наш риск: Qwen4 QSA — ровно
   `DKQ=DV=256`); #33743 (reasoning off), #33752 (tool-парсер), #33751
   (greedy зависит от `-ub` — фиксировать `-b/-ub`). Для бенча: MTP depth 1
   как дефолт, `-fa off` как контрольный прогон 150k/250k, `temperature 0`
   и одинаковые `-b/-ub`.

Итог: **собирается** (13.0-devel → 13.3-runtime, `120a`, +2 флага),
**запускается** командой выше, **256K — да, две карты — да** в режиме
«эксперты в RAM/SSD + кэш», с оговорками по MTP depth и `-fa on`.
