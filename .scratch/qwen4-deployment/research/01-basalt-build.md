# Research: сборка и запуск basalt с Qwen4-35B-A3B (v0.7.0)

Проверено 2026-12-06 по первоисточникам: клон `jesdga95/basalt` (тег `v0.7.0`
= commit `bf55f01d0fcaa512f683524e24eaae744f4209d8`, 2026-12-05 20:26 -0500;
`main` HEAD `c4beef52cc8b6f3e45e8ce0faedee0588e83eaf2`, 2026-12-06 05:52),
GitHub API (release/tag/issue), файлы `serve/`, `src/`, `docs/` из клона,
наш `router/Dockerfile` и `docker-compose.yaml`, прод-контейнер llama-swap
(состав `/usr/local/cuda-13.3/lib64`), хост (nvcc 13.3, Python 3.14.4,
Ubuntu 26.04.1, gcc 15.2). Пак на диске:
`/opt/models/Qwen4-35B-A3B-Basalt/Qwen4-35B-A3B-NVFP4.basalt`,
46 176 601 478 B — сверено со статом.

Ответ одной строкой: **собирается** в стадии `nvidia/cuda:13.0.0-devel-ubuntu24.04`
(CMake 4.2.3 из apt — ≥ 3.24, gcc 13 от devel-образа, `-DBASALT_MODELS=qwen4exp`),
**запускается** на ubuntu:26.04 с уже скопированными CUDA 13.3 runtime-библиотеками
(`libcudart/libcublas/libcublasLt .so.13` — весь список нужных библ уже в образе) +
Python 3.12+ (в образе 3.14) и venv из `requirements.txt`; **обе карты — нет**:
`maxGpus: 1`, peer/split для Qwen4 «not measured», DFlash 2 — одна карта; GPU1 остаётся
свободной. **Важно:** наш пак — «old-form» (46.2 ГБ, BF16-hyper-connections), на
релизе 0.7.0 у него теряется хвост длинных промптов (issue #1540, починено на main
коммитом `97c1041`); для prefill-бенчей 150k/250k собирать **main** (или v0.7.0 +
`97c1041`), а не чистый тег.

## 1. Версия и сборка

### 1.1. Версии (факт, GitHub API + git, 2026-12-06)

- **Релиз v0.7.0 вышел 2026-12-06 01:29 UTC**, «Taken from `main`»: tag commit
  `bf55f01d0fcaa512f683524e24eaae744f4209d8` (2026-12-05 20:26:14 -0500,
  «prefill: the FP4 expert kernel's maps are passed as 64-byte-aligned bytes,
  which MSVC can pass by value»). Release-архивы: `basalt-v0.7.0-linux-x64.tar.gz`
  (115 873 872 B), linux-arm64, windows-x64.
- **`main` ушёл дальше релиза** (c4beef52, 2026-12-06 05:52): 30+ коммитов,
  почти все — `qwen4exp`. Критичный для нас: `97c1041` «qwen4exp prefill: the
  hc read that sums the MoE combine writes outside the combine's inputs» —
  фикс бага потери хвоста промпта (см. 1.5). Также на main: #1391 (tool call
  внутри thinking больше не теряется), #1572 (idle slot возвращает KV-ячейки),
  #1566/#1571 (batch-окна).
- Версия в CMakeLists: `project(basalt VERSION 0.7.0 …)` (v0.7.0, CMakeLists.txt:13).

### 1.2. Что изменилось в 0.7.0 против 0.6.x (release notes, факт)

- Qwen4-35B-A3B — штатная модель; ** continuous batching на общем движке:
  флаги `--batch`, `--slots` и конфиг-ключ `parallel` УДАЛЕНЫ** (#1286);
  слоты (до 64) делаются из KV-пула, лимит — `--max-running` (1..64);
  конфиг со `parallel` не стартует.
- `basalt serve` отвечает сразу (bind-first, проверка моделей в фоне, #1243):
  первый ответ `/` и `/v1/models` через 0.13–0.16 c.
- `basalt serve` требует **Python ≥ 3.12** (#1259).
- Новый формат пака (34.4 ГБ: NVFP4-эксперты с калиброванными масштабами,
  int8 dense + int8 head, FP8 hyper-connections, IQ4_NL n-gram, DFlash 2
  «stored rounded») — **наш пак 46.2 ГБ продолжает работать** («The older pack
  still runs: each tensor is read in the form the pack holds»); апгрейд
  опционален, качество: KLD 0.072 против 0.089.
- Known issue 0.7.0: «Qwen4-35B-A3B decodes slower with a drafter than main
  did before this release… I'm fixing it for 0.7.1» — на main часть фиксов
  уже легла (окна 5–8 строк GDN, роутер 2–3 токенов и пр.).

### 1.3. Требования сборки (docs/platforms.md, docs/building.md, README, факт)

| Компонент | Требование | Источник |
| --- | --- | --- |
| Компилятор | GCC 13+ (Linux), C++20 (`CMAKE_CXX_STANDARD 20`) | platforms.md «Compiler, build»; CMakeLists.txt:16 |
| CMake | 3.24+ (`cmake_minimum_required(VERSION 3.24)`) | CMakeLists.txt:2 |
| CUDA | 13 (сборка в devel-тулките), main-карта sm_120 | platforms.md; CMakeLists.txt:69–76 |
| Python | 3.12+ для `basalt serve`; `find_package(Python3 3.12 COMPONENTS Interpreter QUIET)` | CMakeLists.txt:1258 |
| Сборка ничего не тянет из сети | «The build fetches nothing» — ggml/llama.cpp-части в `src/`, `include/basalt/ggml/` | docs/building.md |
| `-DBASALT_MODELS` | обязателен; `all` или id через `;`; наш — `qwen4exp` (одна форма покрывает Flash-Next и Qwen4) | docs/building.md «Building only some models» |
| Тесты | `BUILD_TESTING=ON` + `ctest`; bench-таргеты только с `-DBASALT_BUILD_BENCH=ON` | docs/building.md; release notes |

Архитектура: по умолчанию CMake ставит `CMAKE_CUDA_ARCHITECTURES` под целевую
платформу — 120 на x86-64 (CMakeLists.txt:3–7, cmake/target_arch.cmake:
«one capability, 12.0 or 12.1 (BASALT_CUDA_CC)»); в devel-образе ubuntu24.04
x86_64 это ровно наш sm_120 — **задавать руками не нужно** (явный
`-DCMAKE_CUDA_ARCHITECTURES=120` допустим для фиксации).

### 1.4. Рантайм-зависимости и soname (факт, CMakeLists + код)

- Слинкованные CUDA-библиотеки — **только cudart, cuBLAS, cuBLASLt**:
  `find_package(CUDAToolkit REQUIRED)` (CMakeLists.txt:68), таргеты
  `CUDA::cudart` (×7), `CUDA::cublas` (×3), `CUDA::cublasLt` (×1) по всему
  дереву; qwen4exp-prefill линкует `${_gpu_blas_target} CUDA::cublasLt`
  (src/models/qwen4exp/qwen4exp.cmake:152). По умолчанию cudart — **статический**
  («CUDA code links the static CUDA runtime by default… A
  -DCMAKE_CUDA_RUNTIME_LIBRARY given overrides», CMakeLists.txt:8–10), но cuBLAS/
  cuBLASLt всегда динамические → в рантайме нужны `libcublas.so.13` и
  `libcublasLt.so.13` минимум.
- Динамически (dlopen) — только `libnvidia-ml.so.1` (src/platform/dynlib.cpp:115)
  и NVML в bench; libcuda comes from the driver на хосте.
- FFmpeg **не линкуется**: загружается в рантайме libavformat/libavcodec/libavutil/
  libswscale релизов 6–9 («nothing is linked or shipped», platforms.md «FFmpeg
  for video»); без него выключено только видео (наши image-пути не страдают).
- NCCL **не используется** нигде (grep по CMake/исходникам пуст) — в отличие от
  Strata, отдельная копия libnccl не нужна.
- Visa-vi наш образ: `/usr/local/cuda-13.3/lib64` уже содержит `libcudart.so.13`,
  `libcublas.so.13` (13.5.1.27), `libcublasLt.so.13` — **добавлять в COPY нечего**.
- `.basalt`-файл: формат v2 (magic `BASALTMF`), конфиг v2 — формат не менялся в 0.7.0.

### 1.5. Известные баги v0.7.0/main, релевантные нашим замерам (факт, GitHub issues)

- **#1540 (открыт 2026-12-06, 12 комментов) — КРИТИЧНО ДЛЯ БЕНЧА:** промпты
  длиннее ~2–3k теряют хвост («trailing instructions not read past ~3k tokens»)
  на **паках с BF16 hyper-connection matrices — это наш первый аплоад
  46 176 601 478 B (sha256 40f7b2c0…)**. Воспроизведён на чистом v0.7.0 (tag
  bf55f01d); bisect: последний хороший `fb5945a3` (main, 12-04), первый
  плохой — performance-ветка перед релизом. Автор нашёл причину (комментарий
  08:28 UTC: memory overlap в prefill-пути MoE combine при BF16-hc) и починил
  коммитом **`97c10413a41a014a9163adab86623cc8c01d2a07`** (main, 2026-12-06
  00:34); юзеры подтвердили на main: «the tail is back on that exact pack».
  Новый офиц. пак 34.4 ГБ (hc_fp8) багом не страдает и на чистом 0.7.0.
  → **Для prefill 150k/250k собираем main ≥ 97c1041; чистый тег v0.7.0
  даёт невалидные prefill-замеры на нашем паке.**
- #1561 (открыт): long-context agent-чаты 185–276k на 0.7.0 — потеря
  инструкций, фейлы tool calls, перечитывание промпта; заявлен также гигантский
  KV-арен при 64 слотах. Подтверждается целесообразность `--max-running 1–2`
  для бенча и аккуратность с 250k.
- #1391: tool call, открытый внутри thinking, терялся — починено на main
  (`650e475`), в релизе 0.7.0 ещё нет.
- #1306 (open): tool call сразу после прозы («design:<tool_call>») возвращается
  текстом. #1277 (open): thinking-off «протекает» в ответ. #1533: KLD выше при
  RAM-tier экспертах по PCIe. #1400: prefill ~12% медленнее после `ed511041`
  (пин cuBLASLt-алгоритма — плата за бит-идентичность).
- Драфт-декод на 0.7.0 медленнее pre-0.7.0 main на conv/prose (up to ~12%,
  release notes Known issues); struct — без изменений.

## 2. Сборка в нашей базе: проверка по исходникам и железу

### 2.1. Стадия сборки — nvidia/cuda:13.0.0-devel-ubuntu24.04 подходит (факт+вывод)

- Требование — CUDA 13 + GCC 13 + CMake 3.24; devel-образ 13.0.0-ubuntu24.04
  содержит nvcc 13.0, gcc-13 (плейсихолдеры), CMake 3.30.x в apt. Всё ≥ требуемого.
- CUDA 13.0 vs 13.3: same-major; мы уже собираем Strata под 13.0 и гоняем на
  13.3-библиотеках (soname `.so.13`, minor-совместимость — подтверждено
  работающим прод-образом v265-capy0.16.11-strata1).
- Хостовая проверка (2026-12-06): `/usr/local/cuda-13.3/bin/nvcc` — release
  13.3, V13.3.73; gcc 15.2.0; Python 3.14.4; apt-кандидат cmake 4.2.3 —
  все выше требований, так что **standalone-сборка на хосте** тоже возможна.

### 2.2. Точная команда сборки (docs/building.md/README, факт)

```sh
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release -DBASALT_MODELS=qwen4exp
cmake --build build -j$(nproc)          # bin/basalt, bin/basalt-bench, bin/basalt-probe, bin/basalt-vision
```

- Единственный нужный для нас id — `qwen4exp` (Qwen4-35B-A3B = Flash-Next
  engine «at its own widths», docs/models/qwen4-35b-a3b.md:1–3); список id —
  в таблице building.md. Незнакомый id/пустое значение останавливают configure
  с перечнем валидных.
- Пак не того shape падает на загрузке: «architecture is 'deepseek41', a
  Basalt model this build left out…» (building.md).
- Тесты: `-DBUILD_TESTING=ON` + `ctest --test-dir build`; kernel parity
  требует GPU (в образе не гоняем).

### 2.3. Dockerfile-эскиз (вывод по факту нашего Dockerfile + upstream Dockerfile)

Upstream `Dockerfile` (v0.7.0) делает ровно это: build-stage
`nvidia/cuda:${CUDA_TAG}-devel-ubuntu24.04` (ARG CUDA_TAG=13.4.3 — мы
пинируем свой 13.0.0), `apt-get install ca-certificates cmake git python3
python3-venv`, копия дерева, `cmake … -DBASALT_MODELS="${BASALT_MODELS}"`,
`cmake --build build -j"$(nproc)"`, venv в `/opt/basalt/.venv`; runtime-стадия
нуждается только в CUDA runtime-библиотеках и python3.

Эскиз стадий для router/Dockerfile (никак не трогает NInfer/Strata — отдельная
стадия + COPY):

```dockerfile
FROM nvidia/cuda:13.0.0-devel-ubuntu24.04 AS basalt-build
ARG BASALT_GIT_REF=c4beef52cc8b6f3e45e8ce0faedee0588e83eaf2   # main >= 97c1041 (фикс #1540), см. 1.5
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential ca-certificates cmake git python3 python3-venv \
    && rm -rf /var/lib/apt/lists/*
RUN git clone https://github.com/jesdga95/basalt /opt/basalt-src \
    && git -C /opt/basalt-src checkout --detach ${BASALT_GIT_REF} \
    && cmake -S /opt/basalt-src -B /opt/basalt-src/build -DCMAKE_BUILD_TYPE=Release \
         -DBASALT_MODELS=qwen4exp \
    && cmake --build /opt/basalt-src/build -j"$(nproc)"

FROM ubuntu:26.04
# ... (текущая runtime-стадия без изменений) ...
# basalt: бинарники + data/profiles + serve + tools + venv. Рантайм-CUDA уже в
# образе (/usr/local/cuda-13.3/lib64: libcudart/libcublas/libcublasLt.so.13);
# FFmpeg 8 (libav*62) уже ставится для NInfer — видео basalt подхватит сам.
COPY --from=basalt-build /opt/basalt-src/build/bin /opt/basalt/bin
COPY --from=basalt-build /opt/basalt-src/data /opt/basalt/data
COPY --from=basalt-build /opt/basalt-src/serve /opt/basalt/serve
COPY --from=basalt-build /opt/basalt-src/tools /opt/basalt/tools
COPY --from=basalt-build /opt/basalt-src/requirements.txt /opt/basalt/requirements.txt
RUN python3 -m venv /opt/basalt/.venv \
    && /opt/basalt/.venv/bin/pip install --no-cache-dir --upgrade pip \
    && /opt/basalt/.venv/bin/pip install --no-cache-dir -r /opt/basalt/requirements.txt
```

Детали, почему именно так:

- **Layout фиксирован самим бинарником**: «A binary finds its install root as
  the directory above itself, and reads the expert profiles from <install
  root>/data/profiles, execs the python of <install root>/.venv for `basalt
  serve` and looks for the basalt-vision sidecar beside itself» (upstream
  Dockerfile header). Т.е. `bin/`, `data/`, `.venv/` должны лежать рядом под
  одним корнем — путь `/opt/basalt` сохраняем как у upstream. Venv-скрипты
  пишут путь абсолютно, поэтому корень одинаков в обеих стадиях (upstream
  comment: «The top directory is the same fixed path in both stages»).
- `data/` копировать **целиком**: в `data/profiles/` лежит
  `qwen4exp-40x256.prof` (профиль эксперт-плейсмента, обученный на 16-ГиБ
  карте 5060 Ti — наш случай); движок ищет
  `<install_root>/data/profiles/qwen4exp-40x256.prof` (src/models/qwen4exp/load/qfn_run.cpp:93–97);
  отсутствие профиля для resident-экспертов — ошибка старта
  («expert profile not found: … ship data/profiles with the engine (or pass
  --mmap-experts…)», qfn_run.cpp:100–104).
- `tools/` копировать: `serve/server.py` добавляет
  `<корень>/tools` в sys.path (serve/server.py:30) — там токенайзер/утилиты.
- Никаких ENV/LD_LIBRARY_PATH глобально не нужно: слинкованные .so.13
  находятся через наш стандартный механизм (у Strata — lib_dirs конфига, у
  NInfer — пер-модельный env). Для basalt в config.d задать `env` с
  `LD_LIBRARY_PATH=/usr/local/cuda-13.3/lib64` в пер-модельном окружении
  llama-swap — как у NInfer. RPATH в бинарях basalt не выставляется (grep по
  CMakeLists пуст) → LD_LIBRARY_PATH обязателен.
- `ulimits memlock=-1` в compose уже стоит (нужен и basalt — page-locked
  эксперт-тиры и checkpoint pool).
- Оценка размера: бинарник `basalt` для одного qwen4exp — сотни МБ (релизный
  архив всех моделей 115 МБ сжатый); прирост образа ~1 ГБ вместе с venv —
  меньше, чем Strata-стадия.
- llama-swap запускает `cmd` без shell: команда вида
  `/opt/basalt/bin/basalt serve /models/Qwen4-35B-A3B-NVFP4.basalt --gpu 0 …`
  — `basalt serve` сам exec'ает `/opt/basalt/.venv/bin/python -m serve.server
  --engine-bin <свой путь>` (src/program/cli/serve.cpp:51–61, exec_replacing),
  поэтому сигналы контейнера идут сразу на C++-бинарь; внутри Python-сервер
  ловит SIGTERM как Ctrl+C и посылает движку QUIT (serve/server.py:761–766).
  Единственный нюанс — llama-swap должен направлять сигнал процессу basalt
  (он же PID командной группы, exec не порождает дочерних на Linux).

## 3. Serve-контракт (факт, serve/ и docs/configuration)

### 3.1. Запуск и модель-ID

```sh
bin/basalt serve /opt/models/Qwen4-35B-A3B-Basalt/Qwen4-35B-A3B-NVFP4.basalt \
    --gpu 0 --kv int8 --max-context 262144 --vision dynamic --host 127.0.0.1 --port <port>
```

- Первый аргумент — путь к `.basalt` (== `--model PATH`; только первый bare-аргумент,
  serve.cpp:39–40); `--config basalt_config.json` — альтернатива (v2: `{"version":2,
  "models":[{"model":…,"kv":…}], "engine":{…}, "server":{"port":…}}`); CLI выигрывает
  у конфига; `api-key` только в CLI.
- Ключевые серверные флаги (serve/config.py:604–760): `--model`, `--alias` (имя модели
  в API), `--host` (default **127.0.0.1**), `--port` (default 8080), `--gpu` ("0",
  "0,1", "all"; default GPU 0 alone), `--gpu-mode` (обязателен при ≥2 картах),
  `--max-running` (1..64), `--kv-pool/--no-kv-pool`, `--vision off|dynamic|cpu|<N>`,
  `--api-key`, `--grammar/--no-grammar`, `--lazy`, `--idle-unload`, `--idle-sleep`,
  `--video-max-tokens`; engine-флаги (`--max-context`, `--kv`, `--spec`, `--drafter`,
  `--ple-io`, `--vram-reserve-mib`, `--kv-resident`, …) передаются сервером движку
  «in order and asks the engine which it accepts» (docs/configuration/index.md
  «How settings are given»).
- `basalt --list-flags` печатает флаги движка без касания CUDA (release notes #1243);
  `basalt --version`, `bin/basalt-bench` для замеров.
- **Модель-ID**: имя в запросе может быть `alias` (default: имя из файла пака) или
  имя файла пака (`served_names()` возвращает `[alias, basename(model_path)]`,
  serve/service.py:148–155). Ответы всегда пишут `svc.model` (alias) —
  serve/handler.py:1356/1370. В одиночной конфигурации запрос без `model` уходит
  единственной модели; с несколькими — 404 (router.service_for, serve/router.py:165–175).
- Слоты: до 64 из KV-пула без настроек; `--max-running N` — потолок (vLLM-стиль);
  `--no-kv-pool` — N слотов × полный контекст фиксированно. `--batch/--slots`
  НЕ существуют в 0.7.0 (удалены).

### 3.2. Эндпоинты (факт, serve/handler.py:513–640)

- `GET /health` и `GET /api/health` — 503 `{"status":"starting"}` во время
  загрузки, 200 после (handler.py:558); `load.percent/load.gib` в `/health`
  и `/metrics` показывают прогресс (docs/running.md:4–6).
- `GET /v1/models`, `GET /v1/models/{id}`, `POST /v1/chat/completions`,
  `POST /v1/completions` (raw), `POST /v1/responses`, **Anthropic:
  `POST /v1/messages`** (+ `output_config.format` = structured outputs) —
  «openai+anthropic» печатается в ready-строке (serve/server.py:609).
- `GET /v1/status` — статус моделей/свайпа/старта (handler.py:601); `GET /props`
  — перечень суперспособностей; `GET /slots` — таблица слотов; `GET /metrics`
  (Prometheus: conversation cache, expert, draft-position, memory figures).
- Streaming: SSE, финальный chunk несёт `usage`; `stream_options.include_usage`
  даёт OpenAI-финальный usage-чанк; **`timings`** — в финальном chunk и в
  non-stream ответе (llama.cpp-совместимое поле, serve/api/openai.py:151–162,
  217–219). Наш бенч-стек ждёт `prompt_n/prompt_ms/predicted_n/…/cache_n/
  draft_n/draft_n_accepted` — ключи подтверждены в serve/service.py:2279,
  2582–2590 (`t.get('cache_n')`, `t.get('prompt_n')`, `t.get('prompt_per_second')`,
  `t['draft_n_accepted']/t['draft_n']`).
- `timings` — request-level wall-clock: `prompt_ms` (чтение промпта),
  `decode_ms` (после prompt setup, с хостом и гэпами) — docs/running.md:65.
- Бонус-роуты: `POST /apply-template` (рендер промпта без слота), `GET/POST
  /tokenize`, `/detokenize`, `POST /unload`/`/load`, `GET /api/logs`,
  `POST /v1/trace` (Perfetto-дамп при `--trace-ring`).

### 3.3. Reasoning (факт, serve/frontend.py:97–106, 700–733; serve/models/qwen4*.py)

- Словарь клиента → внутренний уровень: EFFORT-таблица
  `none|off|minimal|disabled|false|no_think` → thinking-off; `low`, `medium`,
  `high` → соотв.; **`xhigh|max|maximum` → max**; число 1..100 → уровень номера;
  неизвестное — **400** «unknown reasoning effort …: use none, low, medium or max».
- Диалект Qwen4 (`serve/models/qwen4.py:63–67`): encoder принимает
  `xhigh|high|low|off` (serve/models/qwen4_encoding.py:67); сервер маппит
  `max→xhigh`, `medium→high`; `off` — выключение thinking. Дефолт кодировщика
  без усилия — `high` (qwen4_encoding.py:79 `(None,None): "high"`); конфликт
  (enable_thinking=False + уровень) даёт 400 «conflict thinking settings».
- Куда писать: топ-левел `reasoning_effort`, Responses-style
  `reasoning: {"effort": …}`, `chat_template_kwargs.reasoning_effort` —
  приоритет этот же, сверху вниз (frontend.py:709–726); выключение —
  `enable_thinking: false` (топ-левел или chat_template_kwargs),
  `chat_template_kwargs.thinking: false` (Qwen4-своё имя), `reasoning_budget: 0`,
  `reasoning: {"enabled": false}`; усилие как строка конфига — `--reasoning-effort
  none|low|medium|high|xhigh|max` (config.py:719–721), т.е. **`off` как значение
  CLI-флага нет — топ-левел `none`/`off` выключает thinking в запросе**.
- Thinking-budget: `--reasoning-budget-tokens N` (default запроса 0 = нет);
  `budget_tokens` (Anthropic) маппится ≤2048→low, ≤8192→medium, иначе high.
  Стоп-защита от зависания в thinking: `--thinking-loop-tokens 256`.

### 3.4. Tools и structured output (факт, serve/frontend.py:972–1016; serve/api/structured.py)

- `tool_choice`: `"auto"|"none"|"required"`, `{"type":"function","function":{"name":N}}`
  (и Anthropic `{"type":"tool","name":N}`, `{"type":"any"}`); unsupported → 400
  с подсказкой; `required` без tools — 400; именованный, которого нет в
  `tools` — 400 (frontend.py:977–1016). Stream tool calls: `parser(…,
  stream_tools=True)` у Qwen4 — инкрементальные tool_call-дельты в стриме.
- `response_format`: `text`, `json_object`, `json_schema{json_schema:{name,
  schema, strict}}`; валидация в serve/api/structured.py:5–33 (корень schema
  должен быть object, только локальные `$ref`). Держится грамматикой движка
  при `--grammar` (on by default; `strict:true` форсирует независимо).
  Anthropic: `output_config.format` (handler.py:1510–1516). GBNF-самолично:
  `--gbnf-grammar on` + поле `grammar`/`grammar_schema` запроса.
- Vision: `--vision dynamic` (default off!) — энкодер берёт слоты expert-cache
  на время картинки, между картинками VRAM не держит; до 16 384 merged tokens;
  видео до 12 288 merged tokens по умолчанию, `--video-max-tokens` до 262 144,
  требует FFmpeg (наш образ: libav*62 — FFmpeg 8, поддержан релизами 6–9).
- Остановки: `<|im_end|>` и `<|endoftext|>`; сэмплинг-дефолты — из
  `generation_config.json` чека (temp 1.0, top-p 0.95, top-k 20);
  request-поля выигрывают; `n>1` — отказ (400).

## 4. Память и обе карты

### 4.1. Обе карты — НЕТ (факт, models.json + docs/models/index.md + gpus.md)

- Реестр: `{"id": "Qwen4-35B-A3B", …, "maxGpus": 1, "expertsInRam": true}`
  (docs/models/models.json, запись Qwen4). Движок при `gpu 0,1` без
  `gpu-mode` — ошибка старта; поддерживаемые режимы для Qwen4: **peer —
  «not measured», split — «not measured»** (docs/models/index.md:19–20,
  колонка Qwen4-35B-A3B). В gpus.md-таблице режимов Qwen4 вообще отсутствует —
  т.е. peer/split для него не документированы даже как работающие.
- DFlash 2 drafter: «runs on one card (no layer split)» (qwen4-35b-a3b.md:82);
  с несколькими картами drafter по умолчанию — MTP.
- Экспериментальных peer/split-режимов для Qwen4 не нашено: `-DPEER_ADA=ON`
  касается только sm_89-пира для Flash-Next/GLM/DeepSeek/Hy4 (не qwen4exp);
  `gpu-mode pool` (server-only, #1254) — **единственный реальный путь
  задействовать вторую карту**: две отдельные реплики по одной модели
  (каждой нужен свой экземпляр пака/конфиг; для бенча не нужно; в прод не
  влезает: 46 ГБ × 2).
- **Вывод: basalt+Qwen4 — однокарточный движок; GPU1 остаётся свободной
  целиком; красная линия «≥512 MiB на GPU1» соблюдается с запасом.**
  Отпускать `--gpu 0` (явно) — иначе предупреждение «GPU 1 unused» в старте.

### 4.2. Ожидаемая память на 16-ГиБ карте (факт: доки + community-раны)

- Страница модели: «16 GB cards: the experts that do not fit stay in RAM in
  the shared expert tier, with the adaptive swaps placing the ones a
  conversation uses» (qwen4-35b-a3b.md:50–53); референс предшественника
  (pred. research 01): 5060 Ti 16 GiB — ~13.7 GiB VRAM + ~6.0 GiB экспертов в
  RAM (17.5 GB page-locked), cache-hit 99.5%.
- Прямые референсы RTX 5070 Ti 16 GiB: community-раны в репо
  (docs/community/runs/qwen4-35b-a3b/) 2026-12-04 и 2026-12-05: decode
  458.2 и 465.5/525.8 tok/s при `--gpu 0 --max-context 66661 --kv int8`,
  RAM-хост 94/63 GiB (у нас 59 — достаточно; tier всё равно ограничен).
- RAM-составляющие: page-locked эксперт-тиры + checkpoint pool
  (`checkpoint-pool-mib` default 4096, page-locked, «held from start»,
  конфиг-индекс) + prompt-буферы; guard `ram-reserve-mib` default 2048
  (expert tiers берут всё выше него) — держит своп вне игры при 59 GiB.
  memlock ulimit уже -1 в compose.
- `expert-cache auto` берёт «what fits after weights, session and reserve»;
  `vram-reserve-mib` default 700 (floor 320 при 4 слотах на Linux,
  конфиг-индекс) — под графики/scratch/head.
- PLE/n-gram: таблица **внутри пака, читается с SSD построчно по мере
  надобности** («the n-gram table's rows are read from the SSD as they are
  needed», qwen4-35b-a3b.md:51–52); `--ple-io direct` (default) — unbuffered
  чтение мимо file cache; `--ple-io ram` — вся таблица в RAM (быстрее, но
  таблица — большая часть 46-ГБ пака: на 59 GiB RAM нельзя). Row-cache
  движка: 1 048 576 строк по умолчанию, inflight 256 (diagnostics.md
  «--ple-row-cache, --ple-inflight»).
- Влияние на GPU1: ноль — ни P2P, ни peer-буферов у Qwen4 нет; драйверу
  дисплейной карты ничего не остаётся делать.

## 5. Standalone-запуск для бенча (вывод + факты)

### 5.1. Форма: standalone-процесс на хосте (рекомендация)

Проще и чище — **standalone на хосте ВНЕ контейнера**:
- Артефакт один бинарник + tree `/opt/basalt` (bin, data, serve, tools, venv);
  собирается на хосте за один cmake (nvcc 13.3, gcc 15 — оба выше требований)
  или в одноразовом docker-контейнере devel-стадии с копированием tree на хост.
- Никакого docker-runtime/nvidia-runtime overhead, прямые nvidia-smi/VRAM
  замеры, просто SIGTERM, логи в файл. Для повторяемости замеров
  («Benchmark and quality numbers describe native runs, not the container» —
  platforms.md про upstream-образ!) native-прогон — ещё и методически
  правильнее: числа движка в докере upstream прямо не сравнивает.
- Тестовый контейнер (тикет 04) всё равно собирает три движка в один образ —
  для basalt там достаточно COPY того же tree; обе формы воспроизводимы,
  хост-форма проще для iteration (без пересборки образа).
- В **прод-образ** (тикет 12) — строить Dockerfile-стадией из §2.3
  (воспроизводимость пинов важнее скорости итераций).

### 5.2. Готовая команда (вывод, все флаги подтверждены в §3)

```sh
export LD_LIBRARY_PATH=/usr/local/cuda-13.3/lib64   # рантайм-CUDA (dlopen НЕТ, но .so.13 линкуются динамически)
# сборка (хост):
git clone https://github.com/jesdga95/basalt /tmp/basalt-src && git -C /tmp/basalt-src checkout <REF>
cmake -S /tmp/basalt-src -B /tmp/basalt-src/build -DCMAKE_BUILD_TYPE=Release -DBASALT_MODELS=qwen4exp
cmake --build /tmp/basalt-src/build -j32
# tree для запуска (bin + data + serve + tools + venv):
mkdir -p /tmp/basalt-run && cp -r /tmp/basalt-src/build/bin /tmp/basalt-run/bin
cp -r /tmp/basalt-src/{data,serve,tools,requirements.txt} /tmp/basalt-run/
cd /tmp/basalt-run && python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
# запуск:
nohup bin/basalt serve \
    /opt/models/Qwen4-35B-A3B-Basalt/Qwen4-35B-A3B-NVFP4.basalt \
    --gpu 0 --kv int8 --max-context 262144 --vision dynamic --alias qwen4-basalt \
    --host 127.0.0.1 --port 8091 --max-running 2 \
    > /tmp/basalt-serve.log 2>&1 &
```

- env: только `LD_LIBRARY_PATH` (см. выше); `HOME` определяет, куда пишется
  `~/.cache/basalt/<id>/engine.log` — можно перенаправить `HOME=/tmp/basalt-home`.
- Health: `curl http://127.0.0.1:8091/health` → 503 при загрузке, 200 когда готово;
  `/v1/models` для ID.
- Остановка: **SIGTERM** на `basalt` (тот же путь, что Ctrl+C: посылает движку
  QUIT, ждёт завершения; повторный TERM игнорируется; SIGKILL — жёсткий
  fallback, orphan-engine невозможен, т.к. exec без fork).
- Логи: `/tmp/basalt-serve.log` — stdout сервера; движок пишет в
  `~/.cache/basalt/<16-hex-id>/engine.log` (id — хэш пути пака), путь печатается
  строкой `[server] engine log: PATH`; ротация в engine.log.1 при 10 МБ.
- Замеры: `/v1/chat/completions` (stream) несёт `timings` в финальном chunk
  (`prompt_n/prompt_ms/predicted_n/predicted_ms/draft_n/draft_n_accepted/cache_n`)
  — совместимо с нашим протоколом engine-side метрик (docs/benchmarks.md);
  `/metrics` — Prometheus-дубль.
- Для prefill-бенчей 150k/250k: **сборка main ≥ 97c1041** (см. §1.5), иначе
  меряем багу. Для длинных контекстов — `--stall-seconds` больше дефолта 60
  (pack's prompt layers read experts from the SSD: a layer can take longer
  than a decode step, #1076 — конфиг-индекс, «Stalled requests»).

## 6. Риски и чек-лист для тикета 04 (сборка тестового образа)

Риски:

1. **Баг #1540 (BF16-hc пак + v0.7.0):** потеря хвоста промпта > ~3k токенов.
   Пин: main ≥ `97c10413a4`. Проверка до бенчей: запрос с инструкцией в конце
   чанка 40k (needle в хвосте) — отвечает ли.
2. **Пин версии:** бинарник несёт версию в `--version`/строке старта;
   `BUILD.json` у basalt нет — источник правды `basalt --version` + git-ref в
   ARG Dockerfile. Релизы выходят часто; пинируем commit, не `main` в ARG
   (воспроизводимость).
3. **Статический cudart по умолчанию** — бинарь не ищет libcudart; если
   передумаем и захотим shared — `-DCMAKE_CUDA_RUNTIME_LIBRARY=Shared`. Ничего
   менять в COPY-списке CUDA не нужно в обоих случаях (cuBLAS/Lt всё равно
   динамические и уже в образе).
4. **Python ≥ 3.12 в runtime-стадии** — у ubuntu:26.04 это 3.14; venv ставится
   на этапе сборки образа, а не рантайма. Требования пинов requirements.txt
   (numpy 2.5.3 и пр.) ставятся pip'ом без проблем.
5. **`--max-context 262144` на 16 GiB + RAM-тиры:** peer-режима нет, слоты
   из KV-пула; 250k-чанки с 64 слотами по умолчанию могут упереться и в VRAM,
   и в RAM — для бенчей `--max-running 1–2`. Ограничение одной карточки
   подтверждает ожидание карты (максимум контекста фиксируем замером).
6. **Долгие prefill-чтения при PLE с SSD** могут ловить stall-watchdog
   (дефолт 60 c) — для 250k поднять `--stall-seconds` (напр. 300).
7. Vision по умолчанию OFF — для smoke vision в бенч-тикет 06 не забыть
   `--vision dynamic` (или включить в харнесс-команде).

Чек-лист тикета 04:

- [ ] Стадия `basalt-build` в тестовом Dockerfile: пин commit (main ≥ 97c1041,
      проверить `git log --oneline | grep -c qwen4exp` свежесть), cmake-команда
      из §2.2, `-DBASALT_MODELS=qwen4exp`.
- [ ] Runtime-COPY из §2.3: `bin/ data/ serve/ tools/ requirements.txt` в
      `/opt/basalt`, venv той же стадией или RUN в runtime-стадии.
- [ ] `basalt --version` печатает ожидаемое; `basalt --list-flags` работает
      без CUDA.
- [ ] Standalone на хосте: команда §5.2 стартует, `/health` → 200, `/v1/models`
      содержит alias, engine.log печатается в старте.
- [ ] HARNESS-скрипт `.scratch/qwen4-deployment/harness/basalt-start.sh` +
      `basalt-stop.sh` (SIGTERM; вторая посылка не нужна).
- [ ] Дым: короткий chat-запрос c `model: qwen4-basalt` и `timings` в стриме.
- [ ] GPU1 не затронута: nvidia-smi до/после старта (ожидание: 0 MiB от basalt).

## Sources

- Клон https://github.com/jesdga95/basalt: tag `v0.7.0` (bf55f01d, 2026-12-05),
  main `c4beef52` (2026-12-06): README.md, Dockerfile, CMakeLists.txt,
  cmake/target_arch.cmake, docs/building.md, docs/platforms.md,
  docs/configuration/{index,gpus,diagnostics}.md, docs/running.md,
  docs/models/{index,models.json,qwen4-35b-a3b}.md,
  docs/community/runs/qwen4-35b-a3b/*.json (13 ранов), serve/{server,handler,
  service,router,config,frontend}.py, serve/api/{openai,structured}.py,
  serve/models/{qwen4,qwen4_encoding}.py, src/program/cli/serve.cpp,
  src/platform/system.cpp, src/models/qwen4exp/{cli/options.cpp,load/qfn_run.cpp,
  prefill/gemm.cu}, src/models/qwen4exp/qwen4exp.cmake, tools/vision/CMakeLists.txt.
- GitHub API (2026-12-06): release tag v0.7.0 (published 2026-12-06T01:29:13Z,
  body, 3 assets); issues #1540 (+12 комментов, bisect, фикс 97c1041, подтверждения),
  #1561, #1440, #1297, #1510, #1350, #1391, #1463, #1548, #1280, #1265, #1277,
  #1493, #1306, #1533, #1400 (поиск qwen4 is:open).
- Пак на диске: /opt/models/Qwen4-35B-A3B-Basalt/Qwen4-35B-A3B-NVFP4.basalt
  (stat: 46 176 601 478 B = «old-form» из #1540).
- Наш репозиторий: router/Dockerfile (стадии strata-build/runtime, COPY CUDA
  13.3 lib64, ulimits memlock), router/docker-compose.yaml, docs/benchmarks.md
  (протокол engine-side timings).
- Хост (2026-12-06): nvcc 13.3.73 (/usr/local/cuda-13.3), gcc 15.2, Python
  3.14.4, Ubuntu 26.04.1, apt cmake 4.2.3, nvidia-smi 2×5070 Ti 16 GiB
  (оба заняты прод-стеком), 59 GiB RAM, 32 ядра.
