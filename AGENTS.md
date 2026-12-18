# AGENTS.md

Docker-стек локального LLM-инференса: единый маршрутизатор llama-swap с тремя
прямыми `cmd`-моделями в одном контейнере-образе (NInfer, basalt, Strata
0.2.28) — без профилей (ADR-0009), переключение автоматически по запрошенному
ID. Прикладной код — только Go-шов `model-hooks` (`router/model-hooks/`):
юнит-тесты `main_test.go`, CI и линтинга нет. Правка шва проверяется
`go test ./…` в `router/model-hooks/`. Не выдумывать `make`, `npm`,
`pytest` и подобные команды.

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
  (например, `«Движок Strata»`) в английском сообщении допустимы.

## Общая архитектура

Корневой `docker-compose.yaml` задает имя проекта `llm-server` и через
`include` подключает `router/docker-compose.yaml`.

- Сервисы роутера `llama-swap` и `model-hooks` поднимаются всегда (сервисы без
  ключа `profiles:`). `model-hooks` — Go-шов перед роутером (ADR-0010): занимает
  публичный `:8080`, правит тело запроса к `qwen3.8-27b` (`tool_choice`,
  `reasoning_effort`) и нормализует транспортные `Host`/`Origin` к loopback
  (иначе NInfer 0.16.11+ отвечает `403` на LAN/bifrost-адрес), всё остальное
  пересылает без изменений; `llama-swap`
  опубликован только на петле хоста (`127.0.0.1:8081:8080`), контейнер —
  `llama-swap`, образ — `llm-server/router:v265-capy0.16.11-qwen4` (собирается
  из `router/Dockerfile`).
  В образе запинены llama-swap **v265**, NInfer **v0.16.11** (capy-flash),
  **basalt v0.8.0** (форк Strata, `jesdga95/basalt`; тег `v0.8.0` = коммит
  `bb70ebecd4fa0a0413aceaa42922f36b3fe810b7`) и **Strata 0.2.28**
  `e654c31512` (движок 0.1.75.0; build-стадия
  из `/opt/strata-0.2.28`, раскладка `engine/` + `terminal/` с 0.2.16). Все
  движки — дочерние процессы llama-swap через `cmd`; docker.sock не
  монтируется. Бинарник llama.cpp и Strata 0.1.45 из образа удалены
  (ADR-0012).
- Публичный API — `http://localhost:8080` (шов `model-hooks`, за ним llama-swap
  на `127.0.0.1:8081`, ADR-0010). Три model-ID: `qwen3.8-27b` (NInfer),
  `qwen4-35b-a3b-basalt` (basalt v0.8.0, Qwen4 NVFP4, peer на двух картах:
  main GPU0 + peer GPU1) и `qwen4-35b-a3b-strata` (Strata 0.2.28 GGUF
  Q6_K_XL, две карты). Движки
  никогда не работают параллельно — ровно один бэкенд резидентен.
  **Переключение автоматическое по запросу**: любой запрос к любому из трёх ID
  сам приводит систему в нужное состояние (дефолтная exclusive-группа
  llama-swap гарантирует порядок unload→start); ручных шагов нет (ADR-0008,
  ADR-0009, ADR-0012).
- Профилей llama-swap нет (ADR-0009): три прямые `cmd`-модели в одной
  дефолтной exclusive-группе, 404-ловушек нет — `/v1/models` всегда показывает
  три рабочих ID. `hooks.on_startup` пре-лоадит `qwen3.8-27b` (~7.4 c).
- Профиль vLLM удалён (ADR-0009): каталог `vllm/` и include в корневом compose
  снесены; модель хоста `/opt/models/Qwen3.8-27B-NVFP4/` сохранена.
- Пины версий: llama-swap v265 (SHA-256 архива в build-args), NInfer
  `capy-flash v0.16.11` (SHA-256 архива), basalt — git-тег `BASALT_GIT_REF`
  `v0.8.0` в `router/Dockerfile` (коммит `bb70ebecd4`), Strata — тег
  `v0.2.28` = `e654c31512` (исходники — additional context
  `strata-src=/opt/strata-0.2.28`), HF-токенайзер Qwen4 — additional context
  `qwen4-tokenizer`. CUDA 13.3 runtime-библиотеки — из ggml-образа
  `server-cuda13-b10438@sha256:bb81f3e4…6283`. Обновление движка = новый
  пин/тег/сорсы в `router/Dockerfile` + новые build-args +
  `docker compose build llama-swap`.

Решения — ADR-0012 (`docs/adr/0012-qwen4-basalt-strata-topology.md` — Qwen4:
basalt и Strata 0.2.28 вместо strata-ID), ADR-0013
(`docs/adr/0013-qwen4-basalt-v080-peer.md` — basalt v0.8.0: peer, nvfp4,
контекст 1M, парковка сессий), ADR-0009
(`docs/adr/0009-profile-free-three-model-topology.md`), ADR-0006
(`docs/adr/0006-single-endpoint-llama-swap-orchestrator.md`), ADR-0008
(`docs/adr/0008-strata-containerized-auto-swap.md`) и ADR-0007 (superseded,
первоисточник Qwen3.8-контракта); апгрейд NInfer — ADR-0011. Проверка на
живом железе — `docs/research/0014`–`0019`, Qwen4 — замеры и решение:
ADR-0012/ADR-0013, `docs/benchmarks.md`, `docs/research/0017`.

## Единый контракт

Конфигурация роутера: `router/config.yaml` (глобалы, on_startup-прелоад) +
`router/config.d/20-ninfer.yaml`, `40-qwen4-basalt.yaml`,
`50-qwen4-strata.yaml` (по одному движку на файл). Изменение любого из них
требует `docker compose restart llama-swap` (для правок `router/config.yaml`
подменой файла — `up -d --force-recreate`, см. «Команды»).

- Публичных ID три — `qwen3.8-27b`, `qwen4-35b-a3b-basalt`,
  `qwen4-35b-a3b-strata`; все три всегда видны в `/v1/models`.
  Контексты прода: NInfer 196608, basalt 1048576 (1M, `--kv nvfp4`, два
  слота), Strata 262144; вход basalt — text+image (`--vision dynamic`).
  `status: unloaded` у записи — косметика llama-swap (hardcode v265 api.go);
  правдивое состояние — SSE `/api/events` или `/health` upstream-порта
  (ADR-0006).
- Старт: `hooks.on_startup` — прелоад `qwen3.8-27b` (~7.4 c), публичный ID есть
  сразу. Строки `[ERROR] failed to preload model qwen3.8-27b: status 404` в
  старте — косметика: у NInfer нет warmup-эндпоинта, прелоад при этом запускает
  и прогревает движок.
- `sendLoadingState: false` (issues/13, ADR-0006): баннер загрузки llama-swap
  стримится только в `delta.reasoning_content` — канал зашит в код, потребителей
  нет. Холодные старты: NInfer ~7.4 c, basalt ~7–16 c (загрузка весов
  6.8–9.9 c), Strata 18–29 c.
- Reasoning задаёт клиент; сервер мнения не задаёт. Голый ID = дефолт chat
  template у NInfer (thinking + `medium`, `docs/research/0018`).
  NInfer: словарь `none|minimal|low|medium|high|xhigh|max|adaptive`, число →
  `400`; выключить thinking — `chat_template_kwargs: {"enable_thinking": false}`.
  basalt: словарь `none|low|medium|high|max` (`xhigh`=max, `off`=none), число →
  `400`. Strata-Qwen4: словарь `off|low|high|xhigh` (`medium` мапится на high),
  невалидное → `400`.
- Tool calls: все три движка исполняют `tool_choice` auto/required/именованный;
  шов Qwen4 тело не правит (F3/F4 — только `qwen3.8-27b`, ADR-0010).
  Structured output работает и вместе с tools у basalt/strata; у basalt
  `logit_bias` → 400. `repetition_penalty` стрипается у всех трёх
  (`stripParams`), движки его и так игнорируют.
- Sampling — серверный дефолт движка, клиентские поля перекрывают.
  basalt: дефолт движка — гайдовский thinking-набор (1.0/0.95/20/0.0/0.0),
  non-thinking-набор (0.7/0.80/20/0.0/1.5) — на стороне клиента (например
  omp `compat.extraBody`); потолок reasoning 262144
  (`--reasoning-budget-tokens`, ADR-0013, дополнение). Oracle-проба шлюза
  (2026-12-18): `top_k` и `top_p` проходят через bifrost до движка, `min_p`
  шлюз стрипает (гайдовское значение 0.0 = дефолт движка); `temperature` и
  `presence_penalty` движок сверху не ограничивает — проходимость через
  шлюз не проверена. Безопасное подмножество — ADR-0006,
  `docs/research/0013`.
- Старые публичные ID (`qwen3.8`, `-instruct`, алиасы `-chat-*`/`-agent-*`,
  `ornith-9b*`, а также `strata-iq3`/`strata-iq2`) удалены без
  backcompat-алиасов (ADR-0002/0004/0006/0012); миграция выполнена (opencode,
  `bench.py`).

## Переключение движков

**Переключения как отдельного действия нет**: любой запрос к любому из трёх ID
сам приводит систему в нужное состояние — поднимает basalt/Strata, вытесняет их
обратно на NInfer, переключает basalt↔strata. Выбор ID в клиенте или UI
llama-swap (`:8080`) и есть переключение; контракт клиентов не меняется.
После холодного старта запрос платит загрузку весов (NInfer ~7.4 c, basalt
~7–16 c, Strata 18–29 c); при `sendLoadingState: false` запрос молчит —
индикатор только в логах контейнера.

Что остаётся ручным:

- **UI-старт/стоп движка** — Play стартует движок заранее, PowerOff посылает
  SIGTERM (graceful QUIT); список моделей всегда три ID. Выбор движка — только
  через ID.

Конкурентность: запрос к другому ID во время идущего свапа — 200 с ожиданием
(FIFO-сериализация v265). При OOM/зависании — логи контейнера и `nvidia-smi`
(красная линия: ≥ 512 MiB свободной VRAM на дисплейной GPU1).

### Аварийный путь — контейнерные операции

Ручной lifecycle прежних итераций (`strata-use.sh`, юнит `strata.service`,
симлинк `/etc/strata/active.json`) демонтирован и аварийным путём не является.
Отказы чинятся обычными операциями Docker (restart / force-recreate / build /
логи); пошаговый ранбук Qwen4 — `docs/runbook-qwen4.md`, исторический
Qwen3.8-ранбук — `docs/runbook-strata.md`.

## Движок NInfer TP=2 (qwen3.8-27b)

- Движок — релиз `capy-flash v0.16.11` из форка `ValerioDolci/capy-flash`
  (бывший `ninfer-tp2`). SHA-256 архива проверяется на сборке.
- Аргументы `ninfer-serve` — только в `router/config.d/20-ninfer.yaml`
  (секция `cmd`); пер-модельный `env` обязан ставить `/opt/ninfer/lib` первым в
  `LD_LIBRARY_PATH` (своего RPATH у бинарника нет). Шаблон — v22.5
  (`router/ninfer/`, дефолт `medium`), профиль upstream `--profile 27b`,
  контекст 196608.
- Артефакт — `Feyd89/Qwen3.8-27B-QUASAR-QAT-nvfp4-NInfer` (19.18 GB:
  QUASAR-QAT NVFP4, DFlash2, Vision, MTP); прежний glfenix-артефакт остаётся на
  диске как точка отката. Скачивание — `./router/fetch-model.sh`.
- `tool_choice` forced/named NInfer не исполняет (`400`) — F3 живёт в шве;
  reasoning-словарь — см. «Единый контракт». Не проверено (актуальный профиль):
  долгий soak, качество против glfenix, Vision запросом с картинкой —
  `docs/research/0017`.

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

## Движок Strata 0.2.28 (qwen4-35b-a3b-strata)

- Обычный ребёнок llama-swap (ADR-0008); RAM-гейт в
  `router/strata/strata-launch.sh`: MemAvailable < 20 GiB → мгновенный отказ с
  причиной (fail fast), иначе `exec server.py`. Конфиг —
  `router/strata/strata-qwen4-q6.container.json` (абсолютные пути, host
  `0.0.0.0`).
- Прод-путь — Unsloth GGUF UD-Q6_K_XL: trunk-view `trunk40-q6.gguf` (28.3 ГБ) +
  `.strata`-пак экспертов `pack-q6` (782 МБ) + engram Q8_0 (21.8 ГБ) в
  `/opt/models/Qwen4-35B-A3B-GGUF/`; подготовка — идемпотентный
  `scripts/qwen4/init-qwen4-models.sh`. Запуск: `strata-q4
  --pack … --native trunk40-q6.gguf --native-dense-gguf … --ple-gguf engram-Q8_0
  --expert-profile /opt/strata/data/expert-profile-40x256.bin --expert-cache
  auto --prefill 4096 --max-context 262144 --kv int8 --gpu 0,1 --layer-split
  auto --vram-reserve-mib 1024 --spec 2`. Слои 0-22/23-39.
- Замеры (тикет 07 карты `qwen4-deployment`): prefill 11.0k/10.6k/10.2k tok/s,
  TTFT 3.7/14.3/24.6 s,
  decode 143/144/141 tok/s; min free GPU1 1 186 MiB при 256K. `.strata`-паки
  Balanced/Ultra — одна карта, 2.4k prefill, 250K не держит; в прод не идут.
  llama.cpp (`8e821c729`) — эталон, в образ/прод не идёт (713–738 prefill,
  81–93 decode).

## Профиль vLLM — удалён (ADR-0009)

Compose-профиль `vllm` (каталог `vllm/`, include в корневом compose, сервис
`vllm-server`) удалён; модель хоста `/opt/models/Qwen3.8-27B-NVFP4/`
сохранена.

## Команды

```bash
# Роутер (NInfer + basalt + Strata 0.2.28; сервис без compose-профилей)
docker compose up -d --wait --wait-timeout 1800
docker compose logs -f llama-swap
docker compose restart llama-swap     # после изменения router/config*.yaml и router/strata/*
docker compose build llama-swap       # после смены пинов/сорсов движков в router/Dockerfile
docker compose down --remove-orphans

# Шов model-hooks (ADR-0010)
docker compose build model-hooks        # после смены кода шва
docker compose restart model-hooks
docker kill -s HUP model-hooks          # перечитывание hooks.json без пересборки
./router/model-hooks/accept.sh          # приёмка на живом входе
# ежедневная проверка — юниты modelhooks-check.{service,timer} (router/model-hooks/)

# Артефакты Qwen4 (trunk/pack Q6) — идемпотентно
./scripts/qwen4/init-qwen4-models.sh

# Скачивание артефакта NInfer
./router/fetch-model.sh
```

Внимание: `router/config.yaml` смонтирован **одиночным файлом** — правка
подменой файла (rename редактором) меняет инод, и `docker compose restart`
продолжает видеть старое содержимое. Если правили подменой —
`docker compose up -d --force-recreate llama-swap`. `config.d/` и
`router/strata/` смонтированы директориями — там проблема невозможна,
достаточно `restart`.

Публичный API роутера: `http://localhost:8080` (три ID).

## Хост: патченный драйвер и P2P

Решение и цифры — ADR-0005, исследование — `docs/research/0010-p2p-two-5070ti.md`
и `docs/research/0019-capy-flash-p2p-ab.md`; ops-ранбук — `docs/NVIDIA_P2P.md`.

- Драйвер хоста — open-модули ветки `615.71.09-p2p` форка
  `aikitoria/open-gpu-kernel-modules` + vanilla userland 615.71.09.
- GRUB содержит `amd_iommu=on iommu=pt` — осознанный компромисс (ADR-0005).
- Портирование: NInfer TP=2 идёт по P2P; basalt Qwen4 — peer на двух картах
  (main GPU0 + peer GPU1); Strata Qwen4 GGUF — layer split через PCIe
  (28.9 GB/s probe нашем хосте), P2P не используется.
- HWE-ядро не пинится: после обновления ядра пересобрать патченные модули
  (`./scripts/nvidia-p2p/rebuild-modules.sh`), прогнать
  `scripts/nvidia-p2p/p2p-verify.sh` и снять `p2p-snapshot.sh`.
- Красная линия «≥ 512 MiB свободной VRAM на дисплейной GPU1 под пиковой
  нагрузкой»: Qwen4-basalt (peer, 1M) — минимум 721–734 MiB на GPU1 и
  635–657 MiB на GPU0 (приёмка 2026-12-18); Strata Q6 — минимум
  1 186–1 460 MiB при 256K. NInfer-профиль под долгими диалогами
  зафиксировал провал до 19 MiB — документированный регресс (`docs/research/0010`,
  H10).

## Локальные репозитории llama-swap и llama.cpp

Репозитории находятся в папке-родителе: `../llama-swap` и `../llama.cpp`
(llama.cpp в проде не используется, но нужен для эталонных прогонов и
исследований `8e821c729`).

## Сопутствующие проекты

- `scripts/port-forwarding-rules.ps1` (PowerShell Windows-хоста) — **устарел
  и не используется**: достаточно, чтобы `:8080` был доступен по локальной
  сети — все три публичных ID идут через один публичный порт (шов на `:8080`,
  за ним роутер на петле хоста `127.0.0.1:8081`).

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