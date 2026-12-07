# Qwen4-35B-A3B: тесты движков и внедрение в llama-swap

Type: wayfinder:map
Status: closed (2026-12-07: все тикеты 01–17 решены, портфель внедрён)

## Destination

Qwen4-35B-A3B протестирован на нашем железе на трёх движках — **basalt**,
**strata**, **llama.cpp**; по замерам выбран портфель движков/артефактов;
выбранные модели внедрены в llama-swap под публичными ID
`qwen4-35b-a3b-basalt` / `qwen4-35b-a3b-strata` (решение владельца вместо
префиксной формы), доступны через публичный `:8080` (шов `model-hooks`) и
`/v1/models`, `qwen3.8-27b` сохранён;
opencode, AGENTS.md, CONTEXT.md, README, runbook и ADR обновлены; путь
отката известен и проверен.

Предпочтение — движки, использующие **обе карты** при инференсе.
Однокарточный движок (basalt по дизайну `maxGpus: 1`) допускается в прод
только если замеры покажут экстремальную скорость обработки запросов или
существенно большую длину контекста; окончательную планку владелец
фиксирует по результатам тестов (HITL-тикет «Портфель движков»).

## Notes

- **Предшественник:** карта `.scratch/qwen4-integration/map.md` (закрыта
  2026-12-06). Research 01–04, решение 05 и скачанные артефакты 06 —
  входные данные этой карты. Research-файлы:
  `.scratch/qwen4-integration/research/{01-basalt,02-strata,03-llamacpp,04-qwen4-quant-inventory}.md`.
- **Артефакты уже на диске** (22 файла, 282.0 GB, SHA-256 проверены):
  `/opt/models/Qwen4-35B-A3B-{Basalt,Strata,GGUF}/`. Скачивание в эту карту
  не входит.
- **Исполнение входит в карту** (решение владельца 2026-12-06): тесты,
  пересборка образов, правка прод-конфигов и внедрение — задачи этой карты,
  а не следующей.
- **Доступ к железу:** агент может сам останавливать прод-контейнеры на
  время прогона и обязан вернуть исходное состояние после. Тесты движков —
  **напрямую** (standalone-процесс на `127.0.0.1:<port>`), без llama-swap;
  интеграция в роутер проверяется отдельным тикетом после выбора портфеля.
- **Протокол замеров:** `llm-bench` по `docs/benchmarks.md` — prefill
  40k/150k/250k (3 прогона на глубину + decode-пробник), parallel-decode
  solo и `--concurrency 2`; для Qwen4 добавить чанки 250k. Метрики
  engine-side (`timings`), холодный старт, VRAM обоих GPU, RAM/page-locked,
  своп, TTFT/decode, tool calls, vision, reasoning-словарь. Целевой контекст —
  паритет **256K** (решение владельца); больше — бонус, меньше — фиксируем
  максимум и причину.
- **Качество:** только smoke (связный ответ, tool call, vision, отсутствие
  обрыва thinking); сравнительной оценки качества с Qwen3.8 нет.
- **Матрица первой итерации:** basalt NVFP4; strata Balanced + Ultra + strata
  на UD-Q4_K_XL (1M-путь); llama.cpp UD-Q4_K_XL + UD-Q6_K_XL. IQ4_XS и
  Q8_K_XL — только если результаты намекают на выигрыш.
- **Красные линии:** GPU1 (дисплейная) ≥ 512 MiB свободной VRAM; без
  постоянного свопа; 59 GiB RAM; `qwen3.8-27b` (NInfer) обязан продолжать
  работать после всех изменений; `strata-iq3`/`strata-iq2` допустимо удалить
  (решение владельца 2026-12-06).
- **Версии:** берём самые новые на момент сборки (решение владельца);
  точные теги/коммиты/хэши пиним в `router/Dockerfile` и фиксируем в Answer
  тикета сборки. Пересборка действующих образов и обновление пинов разрешены
  (постоянная инструкция владельца 2026-12-05).
- **Топология** (всё в образе роутера vs отдельные контейнеры) — вопрос
  research-тикета 01–03; решение фиксируется в build-тикете.
- **Коммиты:** агент коммитит изменения каждого завершённого тикета
  Conventional Commit на английском (≤ 72 символа, только индекс); research-
  субагенты не коммитят. Документы репозитория — на русском.
- **Скиллы:** `/research` (01–03), `/grilling` + `/domain-modeling`
  (портфель, ID), `/diagnosing-bugs` (отказы движков).
- **Один тикет за сессию** (research-субагенты — исключение). Тикет
  клеймится `Status: claimed` до начала работы.

## Decisions so far

<!-- index: closed tickets only; open tickets are child files in issues/ -->

- [Task: корпус замеров 40k/150k/250k + обёртки](issues/05-task-bench-corpus.md) — 250k досозданы токенизатором Qwen4 (±0.5 %, 6 непересекающихся чанков), harness/bench-{prefill,parallel}.sh + monitor.sh + README, JSON usage/timings.
- [Research: сборка basalt Qwen4](issues/01-research-basalt-build.md) — v0.7.0 (2026-12-06) вышел, но пин main ≥ `97c1041` (фикс потери хвоста промпта #1540 на нашем 46-ГБ old-form паке); `cmake -DBASALT_MODELS=qwen4exp` в той же devel-стадии 13.0, runtime-библ .so.13 уже в образе (NCCL/FFmpeg не нужны), tree `/opt/basalt{,/bin,/data,/serve,/tools,.venv}`; serve: `basalt serve <pack> --gpu 0 --kv int8 --max-context 262144 --vision dynamic`, health `/health`, OpenAI+Anthropic, `timings` в стриме; обе карты — НЕТ (maxGpus 1, peer/split not measured), GPU1 свободна.
- [Research: сборка Strata Qwen4](issues/02-research-strata-build.md) — тег `v0.2.28` (tag-объект `ea6895d` → коммит `e654c31512`), движок 0.1.75.0 (main 0.1.75.2); дерево переехало в 0.2.16 (`engine/`, `terminal/`, `tools/docker/Dockerfile.src`) — наша стадия переписывается; четыре бинаря (`strata` flash_next, `strata` q4_lite, `strata-q4-lite` отдельным проектом, `strata-vision`), все собраны вживую на CUDA 13.3/gcc 15.2; `.strata`-флаги другие (`--model/--max-ctx/--device/--chunk/--ple-io`, без `--pack/--expert-*`), RAM-гейт лаунчера не меняется; `.strata` — ОДНА карта (PR #8097 не смёржен, #7880/#7959/#8000 open), обе карты — только GGUF-путь (`--layer-split auto`); фичи `--parallel/--ram-reserve/1M/vision` гейтятся версией компонента (нет `engine-component.json` в образе → выключены); пороги RAM-гейта снизить до 30/34/32 GiB.
- [Research: сборка llama.cpp Qwen4](issues/03-research-llamacpp-build.md) — пин master `8e821c7292` (`b13033-2`, есть тег `b13033`; #33626 + #33698 moe-cache direct I/O + MTP-фиксы); собирается в той же devel-стадии 13.0 (`120`→`120a`, `-Wl,--allow-shlib-undefined`, `-DGGML_CUDA_NCCL=OFF`, `-DLLAMA_BUILD_UI=OFF`), библи 117 MiB, runtime 13.3 покрывает; запуск `-m shard1 --ple engram --load-mode mmap --lazy-mode on -ot per_layer_token_embd=CPU --mmproj -ngl all -sm layer -c 262144 -ctk/-ctv f16 -fa on --spec-type draft-mtp --spec-draft-n-max 2 --moe-cache-mib ~8000 -fit off -np 1`; KV 25 KiB/токен → 256K = 6.25 GiB (да), 1M = 25 GiB; эксперты 16.7–33.4 GiB в VRAM не влезают → эксперты в RAM + moe-cache, обе карты делят attn/KV/кэш; риски: MTP depth≥2 (#33673), `-fa on` на 20k+ prefill (#33871), reasoning `off`→500 (#33743), tool-пустой аргумент (#33752), greedy зависит от `-ub` (#33751).
- [Task: замеры basalt NVFP4](issues/06-task-bench-basalt.md) — prefill 9.4k/10.5k/10.3k tok/s, TTFT 4.3/14.3/24.5 s, decode 189/185/171 tok/s при 256K; GPU1 свободна (15 061 MiB), обе карты — нет; своп под давлением RAM-тиров; 256K верх — 259 968 prompt.
- [Task: замеры llama.cpp UD-Q4_K_XL](issues/08-task-bench-llamacpp.md) — prefill 738/720/713 tok/s, TTFT 54/209/352 s, decode 93/86/81 tok/s на 256K (обе карты, layer split, min free GPU1 5208 MiB); 13× медленнее basalt на prefill; Q6 не гоняли (RAM).
- [Task: замеры Strata Qwen4](issues/07-task-bench-strata.md) — GGUF-путь на двух картах: Q4 prefill 11.6k/11.2k/10.6k tok/s, decode 165/161/156, TTFT 3.5/13.5/23.7 s; Q6 11.0k/10.6k/10.2k, decode 143/144/141; `.strata` Balanced — одна карта, 2.4k prefill, 250k упирается в RAM; structured+tools=200, vision нужен `--vision`.
- [Task: contract-smoke Qwen4](issues/09-task-contract-smoke.md) — все три движка исполняют forced tool_choice (F3 не нужна), structured+tools=200 у basalt/strata и 400 у llama.cpp; словари effort разные (basalt none/low/medium/high/max, strata off/low/high/xhigh, llama low/high/xhigh), `off` в kwargs → 500 у llama.cpp (#33743); шов тело не трогает.
- [Task: 256K и две карты — матрица](issues/10-task-long-context-dual-gpu.md) — 256K проходят basalt (259 968 prompt, needle ✓), strata-GGUF Q4/Q6 и llama.cpp Q4; обе карты реально у strata-GGUF и llama.cpp, basalt — одна; быстрейший на одной карте базальт (10.3k prefill/171 decode), strata-GGUF Q4 — +10–13 % prefill, −8–12 % decode. Готово для HITL 11.
- [Решение: портфель Qwen4](issues/11-grilling-portfolio.md) — в прод идут `qwen4-35b-a3b-basalt` (NVFP4, одна карта) и `qwen4-35b-a3b-strata` (Q6, две карты); `strata-iq3/iq2` удаляются, `qwen3.8-27b` остаётся с прелоадом; hooks для Qwen4 не нужны; гейт strata-Q6 20 GiB.
- [Task: финальный образ и прод-конфиг](issues/12-task-final-image-config.md) — образ `llm-server/router:v265-capy0.16.11-qwen4` (basalt a942f448 + Strata 0.2.28 e654c315 + NInfer); новые ID `qwen4-35b-a3b-basalt`/`qwen4-35b-a3b-strata`, старые strata-ID удалены; стек healthy, все три ID отвечают через :8080.
- [Task: model-hooks для Qwen4](issues/13-task-model-hooks.md) — правила не нужны: forced tool_choice исполняется движками (проверено через :8080, в логах шва нет transform для Qwen4); accept.sh PASS, hooks.json без изменений.
- [Task: приёмка интеграции](issues/14-task-integration-acceptance.md) — стек healthy, 3 ID на :8080/:8081, swap-цикл 9–24 c, 256K через шов 200, accept.sh PASS, min free GPU1 1372 MiB; откат — старый образ + `git revert 22b47f47ef`.
- [Task: opencode Qwen4](issues/15-task-opencode.md) — llama-swap provider: удалены strata-iq3/iq2, добавлены `qwen4-35b-a3b-basalt` (off/low/medium/high/max) и `qwen4-35b-a3b-strata` (off/low/medium/high/xhigh); проверено `opencode run` на обоих, JSONC валиден.
- [Task: документация и ADR Qwen4](issues/16-task-docs-adr.md) — ADR-0012, `docs/runbook-qwen4.md`, AGENTS.md/CONTEXT.md/README.md/benchmarks.md обновлены под basalt+Strata 0.2.28 и три ID.

## Not yet specified

Не осталось: все вопросы карты закрыты решениями тикетов 11–12 (портфель
basalt + strata Q6; ID `qwen4-35b-a3b-*`; удаление strata-iq3/iq2; прелоад
`qwen3.8-27b`; hooks без правил; гейт strata 20 GiB). Открытые хвосты
(вне Destination): сравнительная оценка качества Qwen4 vs Qwen3.8,
strata-`.strata`-паки при мёрже PR #8097, UD-Q8_K_XL, мониторинг Qwen4.

## Out of scope

- Сравнительная оценка качества моделей сверх smoke — отдельное усилие.
- Квантизации вне скачанного набора (1–3-бит, BF16, FP8) и повторная
  квантизация/конвертация артефактов.
- vLLM/SGLang и другие движки, кроме basalt/strata/llama.cpp.
- Обучение/дообучение, изменение драйвера/P2P и ядра хоста (если сборка
  не упрётся — отдельное решение, не тикет этой карты).
- Переписывание истории публичных ID Qwen3.8 и миграция внешних
  потребителей, кроме перечисленных в Destination.


## Финальные цифры и решение (2026-12-07)

- **Портфель:** `qwen4-35b-a3b-basalt` (basalt main `a942f448`, NVFP4,
  одна карта, ctx 262144) и `qwen4-35b-a3b-strata` (Strata 0.2.28
  `e654c31512`, GGUF UD-Q6_K_XL, две карты, ctx 262144). `qwen3.8-27b`
  (NInfer) сохранён и прелоадится. llama.cpp и `.strata`-паки — вне прода.
- **Скорость (256K, needle ✓):** basalt — 10.3k prefill / 171 decode;
  strata-Q6 — 10.2k / 141 (обе карты); llama.cpp — 713 / 81 (эталон);
  `.strata` Balanced — 2.4k, 250K не держит.
- **Память:** basalt — GPU0 13 GiB, GPU1 свободна (15 061 MiB), ~6.4 GiB
  pinned RAM; strata-Q6 — min free GPU1 1 186 MiB при 256K, своп не рос
  (фоновые сборки дали временный пик); гейт 20 GiB.
- **Контракт:** три ID, forced tool_choice исполняется всеми движками,
  structured+tools 200 у basalt/strata, effort-словари разные
  (`none|low|medium|high|max` / `off|low|high|xhigh`).
- **Образ:** `llm-server/router:v265-capy0.16.11-qwen4` (`9d1cc1ad3490`,
  6.25 GB), стек healthy, приёмка 14 PASS, accept.sh PASS.
- **Откат:** образ `llm-server/router:v265-capy0.16.11-strata1` + `router/*`
  до `22b47f47ef`; opencode-бэкап `opencode.jsonc.bak-20261207-qwen4`.
