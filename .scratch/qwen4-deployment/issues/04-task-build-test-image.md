# Task: собрать тестовый образ с тремя движками Qwen4 и standalone-харнесс

Status: resolved
Type: task
Blocked by: 01, 02, 03

## Question

(AFK) По итогам research 01–03 собрать **тестовый образ** с basalt, Strata
0.2.x и llama.cpp, поддерживающий запуск Qwen4-35B-A3B standalone, и
подготовить харнесс для прогонов без llama-swap.

Требования:

- Отдельный тестовый тег (например `llm-server/router:qwen4-test-<date>`),
  не меняющий текущий прод-образ; прод-контейнеры на время сборки не
  пересоздавать.
- В образе — все три движка и их runtime-зависимости; версии/хэши/коммиты
  из research 01–03, точные пины — в Dockerfile и Answer.
- Standalone-скрипты запуска/останова для каждого движка в
  `.scratch/qwen4-deployment/harness/` (или `router/qwen4/`, если решено
  переносить в репозиторий): basalt, strata (Balanced/Ultra/GGUF), llama.cpp
  (Q4/Q6), с путями к `/opt/models` и свободными портами.
- Проверка: каждый движок стартует и отвечает на health/`/v1/models`;
  холодный старт и первичные ошибки записаны. Тесты на GPU — только после
  остановки прод-стека (разрешение владельца).
- Никаких правок прод-`config.d/`, `config.yaml`, compose и `hooks.json` —
  это тикет 12.

Resolved when: образ собран, харнесс лежит в репозитории/`.scratch`, каждый
движок запускается standalone, Answer содержит тег образа, пины, команды и
известные проблемы.

## Answer

Сделано 2026-12-06.

**Образ:** `llm-server/router:qwen4-test-20261206` (`ffe41d32c323`, 7.89 GB) —
поверх текущего прод-образа (runtime ubuntu:26.04 + CUDA 13.3 + FFmpeg 8);
прод-тег не менялся. Dockerfile — `.scratch/qwen4-deployment/router.qwen4-test.Dockerfile`
(сборка с `--build-context strata-src=/tmp/strata-src`, `qwen4-tokenizer=…/buildctx/qwen4-tokenizer`).

**Пины:** basalt `a942f4483074` (main, v0.7.0+фиксы, ≥ `97c1041`); Strata
`v0.2.28` = `e654c31512de7dce66cd767c210ffb28d8e26fb9` (движок 0.1.75.0);
llama.cpp `8e821c7292c94a291e9b8e8ae4b4bf0debcb0e5b` (b13033-2).

**Раскладка в образе:** `/opt/basalt/{bin,data,serve,tools,.venv}`;
`/opt/strata-0.2.28/{engine/strata,engine/strata-q4,engine/strata-q4-lite,
engine/strata-vision,serve,tools,strata_control,data,.venv,tokenizers/qwen4/tokenizer}`;
`/opt/llama/bin/{llama-server,lib*.so*}`. Прод-дерево `/opt/strata` (0.1.45)
не тронуто (`strata --version` → 0.1.45).

**Проверка в образе:** `basalt --version` → `v0.7.0`; `llama-server --version`
→ `1.1.1-dev (build 13035, commit 8e821c729)`, gcc 13.3; `strata` /
`strata-q4` → `0.1.75.0`, `strata-q4-lite` → `0.1.75.0`; сконвертированный
tokenizer на месте; NInfer-файлы образа не менялись.

**Standalone-харнесс** (`.scratch/qwen4-deployment/harness/`): `basalt-start.sh`,
`strata-start.sh <balanced|ultra|gguf-q4|gguf-q6>`, `bench-prefill.sh`,
`bench-parallel.sh`, `monitor.sh`, README с деревьями/командами. Хост-деревья
собраны из тех же пинов: `~/qwen4-build/{basalt-run,strata-run,llama}`.

**Найденные проблемы (вход в бенч-тикеты):**
- basalt в образе/на хосте требует `LD_LIBRARY_PATH=/usr/local/cuda-13.3/lib64`
  (RPATH нет); в дереве `serve/` нужен `tools/`.
- Strata `.strata` + `--mtp MTP.strata --spec 2` при 256K:
  `MTP init: cudaMalloc … out of memory` → движок выходит; без MTP 262144
  стартует, но prefill 150k→250k упирается в RAM (PLE 10.7 GiB не
  пиннится из-за `RLIMIT_MEMLOCK=0` у процесса; движок выходит «out of RAM»).
- llama.cpp: чтобы влезть в 2×16 ГиБ, обязательны `-cmoe` (или `-ot
  ffn_.*_exps=CPU`), `-fa on`, `-ub 512 -b 2048`; с `-fa off`/большим ubatch
  падает на аллокации compute-буфера. 256K стартует (n_ctx_slot=262144).

GPU-прогоны шли при остановленном прод-стеке (`docker stop llama-swap
model-hooks`); исходное состояние возвращается после бенч-тикетов 06–08.
