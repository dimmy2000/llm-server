# AGENTS.md

Docker-стек локального LLM-инференса: единый маршрутизатор llama-swap с одной
прямой `cmd`-моделью — Qwen4-35B-A3B на basalt v0.8.0 (peer на двух картах).
NInfer (`qwen3.8-27b`) и Strata (`qwen4-35b-a3b-strata`) выведены, шов
`model-hooks` удалён, llama-swap занимает публичный `:8080` (ADR-0014).
Прикладного кода сервиса в репозитории нет: только Dockerfile, compose-файлы,
конфигурации движка и скрипты; CI и линтинга нет. Не выдумывать `make`,
`npm`, `pytest` и подобные команды.

## Коммиты

- **Сообщения коммитов — только на английском языке** (документы репозитория
  остаются на русском). Русские сообщения в историю не добавлять.
- Формат — Conventional Commit: `type(scope): строчное описание в императиве`
  (≤ 72 символа, без точки в конце), body объясняет «что и зачем», footer
  `BREAKING CHANGE:` при ломающем изменении. Собирать коммит навыком
  `conventional-commit`: он коммитит только содержимое индекса.
- Перед коммитом проверить текст сообщения: только ASCII (кириллица, «умные»
  кавычки, длинные тире и прочие случайные символы — ошибка), строки ≤ 72
  символа. Названия русских разделов документов в кавычках
  (например, `«Движок basalt»`) в английском сообщении допустимы.

## Общая архитектура

Корневой `docker-compose.yaml` задает имя проекта `llm-server` и через
`include` подключает `router/docker-compose.yaml` и
`embeddings/docker-compose.yaml`.

- Сервис `llama-swap` поднимается всегда (без ключа `profiles:`). Контейнер —
  `llama-swap`, образ — `llm-server/router:v265-basalt0.8.0` (собирается из
  `router/Dockerfile`). Публичный вход — `http://localhost:8080`, он же UI и
  API llama-swap; шва `model-hooks` и порта `8081` больше нет (ADR-0014).
  Docker-сокет не монтируется.
- В образе запинены llama-swap **v265** и **basalt v0.8.0** (форк Strata,
  `jesdga95/basalt`; тег `v0.8.0` = коммит
  `bb70ebecd4fa0a0413aceaa42922f36b3fe810b7`). CUDA 13.3 runtime-библиотеки —
  из ggml-образа `server-cuda13-b10438@sha256:bb81f3e4…6283`. Обновление
  движка = новый пин/тег в `router/Dockerfile` + новые build-args +
  `docker compose build llama-swap`.
- Публичный контракт — один model-ID `qwen4-35b-a3b-basalt` (basalt v0.8.0,
  Qwen4 NVFP4, peer: main GPU0 + peer GPU1, контекст 1048576, два слота,
  text+image). Движок — дочерний процесс llama-swap через `cmd`; он один и
  резидентен после прелоада. Переключений и свапов нет.
- Профилей llama-swap нет (ADR-0009): одна прямая `cmd`-модель в дефолтной
  exclusive-группе, 404-ловушек нет — `/v1/models` всегда показывает один
  рабочий ID. `hooks.on_startup` прелоадит `qwen4-35b-a3b-basalt` (7–16 c).
- Профиль vLLM удалён (ADR-0009): каталог `vllm/` и include в корневом compose
  снесены; модель хоста `/opt/models/Qwen3.8-27B-NVFP4/` сохранена.
- Пины версий: llama-swap v265 (SHA-256 архива в build-args), basalt —
  git-тег `BASALT_GIT_REF` `v0.8.0` в `router/Dockerfile` (коммит
  `bb70ebecd4`). Стадии NInfer/Strata, их build-args и build-контексты удалены
  (ADR-0014).

Решения — ADR-0014 (`docs/adr/0014-basalt-only-single-model-topology.md` —
basalt единственная модель, шов удалён, `:8080` напрямую), ADR-0013
(`docs/adr/0013-qwen4-basalt-v080-peer.md` — basalt v0.8.0: peer, nvfp4,
контекст 1M, парковка сессий), ADR-0009
(`docs/adr/0009-profile-free-three-model-topology.md` — безпрофильная
механика; состав моделей superseded ADR-0014), ADR-0006
(`docs/adr/0006-single-endpoint-llama-swap-orchestrator.md` — единый endpoint
и контракт reasoning). Исторические: ADR-0008 (Strata-контейнер), ADR-0010
(шов), ADR-0011 (NInfer), ADR-0012 (basalt+Strata) — superseded ADR-0014.
Проверка на живом железе — `docs/research/0014`–`0021`, замеры и приёмка
basalt — `docs/benchmarks.md`, `docs/research/0017`/`0021`.

## Единый контракт

Конфигурация роутера: `router/config.yaml` (глобалы, on_startup-прелоад) +
`router/config.d/40-qwen4-basalt.yaml` (единственный движок). Изменение любого
из них требует `docker compose restart llama-swap` (для правок
`router/config.yaml` подменой файла — `up -d --force-recreate`, см.
«Команды»).

- Публичный ID один — `qwen4-35b-a3b-basalt`; всегда виден в `/v1/models`.
  Контекст прода 1048576, вход text+image (`--vision dynamic`), tools: true.
  `status: unloaded` у записи — косметика llama-swap (hardcode v265 api.go);
  правдивое состояние — SSE `/api/events` или `/health` upstream-порта
  (ADR-0006).
- Старт: `hooks.on_startup` — прелоад `qwen4-35b-a3b-basalt` (7–16 c),
  публичный ID есть сразу; первый запрос не платит загрузку. Косметической
  404-строки прелоада (как у прежнего NInfer) у basalt нет — есть `/health`.
- Reasoning задаёт клиент; сервер мнения не задаёт. Голый ID = дефолт
  thinking-набора движка. basalt: словарь `none|low|medium|high|max`
  (`xhigh`=max, `off`=none), число → `400`. Выключить thinking —
  `chat_template_kwargs: {"enable_thinking": false}`.
- Tool calls: basalt исполняет `tool_choice` auto/required/именованный;
  structured output работает и вместе с tools; `logit_bias` → 400.
  `repetition_penalty` стрипается (`stripParams`), движок его игнорирует.
- Sampling — серверный дефолт движка (гайдовский thinking-набор Qwen4),
  клиентские поля перекрывают; non-thinking-набор (0.7/0.80/20/0.0/1.5) —
  на стороне клиента (например omp `compat.extraBody`). Потолок reasoning
  262144 (`--reasoning-budget-tokens`, ADR-0013); серверного потолка
  final-response нет — потолок на стороне клиентов (`max_tokens`).
- Удалённые ID (`qwen3.8-27b`, `qwen4-35b-a3b-strata`, `qwen3.8`,
  `-instruct`, алиасы `-chat-*`/`-agent-*`, `ornith-9b*`, `strata-iq3`/`iq2`)
  в контракт не входят и алиасов не имеют (ADR-0002/0004/0006/0012/0014).
  Внешние конфиги клиентов (omp, opencode, bifrost) чистятся отдельным шагом
  вне репозитория; Hindsight уже использует basalt-ID.

## Состояния и холодный старт

Переключать нечего: одна модель, прелоад при старте контейнера, затем
резидентность до остановки. `sendLoadingState: false` (issues/13, ADR-0006):
in-stream баннера загрузки нет, прогресс — только в логах контейнера. Холодный
старт basalt — 7–16 c (веса 6.8–9.9 c), платит старт контейнера, не первый
запрос.

Конкурентность: два слота (`--max-running 2`), FIFO-сериализация v265. При
OOM/зависании — логи контейнера и `nvidia-smi` (красная линия: ≥ 512 MiB
свободной VRAM на дисплейной GPU1).

Что остаётся ручным:

- **UI-старт/стоп движка** — Play стартует движок заранее, PowerOff посылает
  SIGTERM (graceful QUIT); следующий запрос снова поднимает движок.

### Аварийный путь — контейнерные операции

Ручной lifecycle прежних итераций (`strata-use.sh`, юнит `strata.service`,
симлинк `/etc/strata/active.json`) демонтирован и аварийным путём не является.
Отказы чинятся обычными операциями Docker (restart / force-recreate / build /
логи); пошаговый ранбук — `docs/runbook-qwen4.md`, исторический
Qwen3.8-ранбук — в git-истории.

## Движок basalt v0.8.0 (qwen4-35b-a3b-basalt)

- Релизный тег `v0.8.0` (`bb70ebecd4fa0a0413aceaa42922f36b3fe810b7`);
  в v0.8.0 нет `requirements.txt` — зависимости ставятся из `pyproject.toml`
  по `uv.lock` в `.venv` на системном Python 3.14.4. В `/opt/basalt/bin/` —
  `basalt`, `basalt-bench`, `basalt-vision` (sidecar динамического
  vision-энкодера). Каталог `/opt/basalt/{bin,data,serve,tools,.venv}` —
  install root над бинарником. Health `/health`; `timings` в стриме;
  SIGTERM = останов.
- Peer на двух картах: `--gpu 0,1 --gpu-mode peer`, main — недисплейная
  GPU0, peer — дисплейная GPU1 с `--peer-reserve-mib 1024` (красная линия
  ≥ 512 MiB с запасом). Остальные флаги: `--kv nvfp4 --max-context 1048576
  --reasoning-budget-tokens 262144 --vision dynamic --max-running 2
  --ple-io direct --ram-reserve-mib 10240`;
  `env: LD_LIBRARY_PATH=/usr/local/cuda-13.3/lib64` (RPATH нет).
- Потолок вывода по официальному гайду Qwen4 (тикет 08, ADR-0013,
  дополнение): `--reasoning-budget-tokens 262144` — дефолтный потолок
  thinking (явный бюджет запроса его переопределяет; при малом `max_tokens`
  движок урезает thinking до остатка комнаты, строка лога `[server] thinking
  budget N tokens, output cap M (answer-room auto)`). Серверного потолка
  final-response в v0.8.0 нет — потолок на стороне клиентов (`max_tokens`).
- Пак — официальный NVFP4 Qwen4-35B-A3B-Basalt-20261215
  (`/opt/models/Qwen4-35B-A3B-Basalt-20261215/Qwen4-35B-A3B-NVFP4.basalt`,
  34.4 ГБ, SHA-256 `09bc931b1a7b8e2544fcc2b9d8c567f72e778fd4b4cbad0d7c21f7a74e3d07c0`).
  Старый old-form пак 46.2 ГБ (`/opt/models/Qwen4-35B-A3B-Basalt/`) остаётся
  на диске точкой отката. `--gpu-plan` (тикет 02) на 1048576 — `fits`: все
  10 240 маршрутизируемых экспертов в VRAM, два слота; запасной план
  `--kv int8` — 677888 при двух слотах (при 1048576 int8 не стартует).
- Парковка сессий: RAM-ярус 28 GiB на 14 разговоров
  (`--conversation-cache-mib 28672 --conversation-cache-slots 14
  --conversation-cache-min-free-mib 10240`), дисковый ярус 64 GiB с очередью
  записи 8 GiB (`--conversation-cache-disk-mib 65536
  --conversation-cache-disk-queue-mib 8192 --conversation-cache-dir
  /opt/models/cache`). `/opt/models/cache` — отдельный rw-маунт поверх ro
  `/models`; файлы `<hex>-<hex>.bcs`, переживают перезапуск движка.
- Старт (лог): `loaded 32.5GiB 9.9s cuda0=13.5GiB cuda1=12.9GiB ram=6.1GiB`,
  `kv 0.1/10.6GiB cuda0 elastic slots=2 ceiling=1559552`,
  `slots 2 × up to 1048576 ctx`, `weights loaded, ctx=1048576 images=on`.
  Холодный старт: веса 6.8–9.9 c, полный — до ~16 c.
- Приёмка 2026-12-18 (тикет 05): два одновременных потока по 262 485
  токенов — оба 200, prefill 9.7/10.3 c на поток, TTFT 10.4/20.1 c; одиночный
  промпт 1 048 496 токенов — needle на глубине ~524k найден, prefill 52.3 c
  (20.0k tok/s), decode 67.2 tok/s. Min free GPU1 721–734 MiB, GPU0
  635–657 MiB, `MemAvailable` ≥ 23.63 GiB, VmSwap 0, swap без роста.
  Замеры одной карты на старом паке (2026-12-06) — исторические.

## Команды

```bash
# Роутер (llama-swap + basalt; сервис без compose-профилей)
docker compose up -d --wait --wait-timeout 1800
docker compose logs -f llama-swap
docker compose restart llama-swap     # после изменения router/config*.yaml
docker compose build llama-swap       # после смены пинов/сорсов движка в router/Dockerfile
docker compose down --remove-orphans
```

Внимание: `router/config.yaml` смонтирован **одиночным файлом** — правка
подменой файла (rename редактором) меняет инод, и `docker compose restart`
продолжает видеть старое содержимое. Если правили подменой —
`docker compose up -d --force-recreate llama-swap`. `config.d/` смонтирован
директорией — там проблема невозможна, достаточно `restart`.

Публичный API роутера: `http://localhost:8080` (один ID).

## Хост: патченный драйвер и P2P

Решение и цифры — ADR-0005, исследование — `docs/research/0010-p2p-two-5070ti.md`
и `docs/research/0019-capy-flash-p2p-ab.md`; ops-ранбук — `docs/NVIDIA_P2P.md`.

- Драйвер хоста — open-модули ветки `615.71.09-p2p` форка
  `aikitoria/open-gpu-kernel-modules` + vanilla userland 615.71.09.
- GRUB содержит `amd_iommu=on iommu=pt` — осознанный компромисс (ADR-0005).
- Патченный драйвер ставился ради NInfer TP=2; после вывода NInfer он остаётся
  на хосте, но документированного требования со стороны basalt peer нет.
  Вопрос снятия патча — отдельное хостовое решение, не часть уборки репозитория.
- HWE-ядро не пинится: после обновления ядра пересобрать патченные модули
  (`./scripts/nvidia-p2p/rebuild-modules.sh`), прогнать
  `scripts/nvidia-p2p/p2p-verify.sh` и снять `p2p-snapshot.sh`.
- Красная линия «≥ 512 MiB свободной VRAM на дисплейной GPU1 под пиковой
  нагрузкой»: basalt (peer, 1M) — минимум 721–734 MiB на GPU1 и 635–657 MiB
  на GPU0 (приёмка 2026-12-18). NInfer-профиль под долгими диалогами
  зафиксировал провал до 19 MiB — исторический регресс (`docs/research/0010`,
  H10).

## Локальные репозитории llama-swap и llama.cpp

Репозитории находятся в папке-родителе: `../llama-swap` и `../llama.cpp`
(llama.cpp в проде не используется, но нужен для эталонных прогонов и
исследований `8e821c729`).

## Сопутствующие проекты

- `scripts/port-forwarding-rules.ps1` (PowerShell Windows-хоста) — **устарел
  и не используется**: достаточно, чтобы `:8080` был доступен по локальной
  сети — все запросы идут через публичный порт llama-swap.

## Agent skills

### Issue tracker

Issues live as local markdown files under `.scratch/<feature>/` in this repo, one
ticket per file. See `docs/agents/issue-tracker.md`.

### Triage labels

The five default triage roles, each label string equal to its name —
`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`.
See `docs/agents/triage-labels.md`.

### Domain docs

Single-context — one `CONTEXT.md` at the repo root plus `docs/adr/` for
architectural decisions. See `docs/agents/domain.md`.