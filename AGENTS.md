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
  **basalt main** `a942f448` (форк Strata, `jesdga95/basalt` — фикс #1540
  обязателен) и **Strata 0.2.28** `e654c31512` (движок 0.1.75.0; build-стадия
  из `/opt/strata-0.2.28`, раскладка `engine/` + `terminal/` с 0.2.16). Все
  движки — дочерние процессы llama-swap через `cmd`; docker.sock не
  монтируется. Бинарник llama.cpp и Strata 0.1.45 из образа удалены
  (ADR-0012).
- Публичный API — `http://localhost:8080` (шов `model-hooks`, за ним llama-swap
  на `127.0.0.1:8081`, ADR-0010). Три model-ID: `qwen3.8-27b` (NInfer),
  `qwen4-35b-a3b-basalt` (basalt, Qwen4 NVFP4, одна карта) и
  `qwen4-35b-a3b-strata` (Strata 0.2.28 GGUF Q6_K_XL, две карты). Движки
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
  `capy-flash v0.16.11` (SHA-256 архива), basalt — git-pin `BASALT_GIT_REF`
  в `router/Dockerfile` (main `a942f448`, v0.7.0+фиксы), Strata — тег
  `v0.2.28` = `e654c31512` (исходники — additional context
  `strata-src=/opt/strata-0.2.28`), HF-токенайзер Qwen4 — additional context
  `qwen4-tokenizer`. CUDA 13.3 runtime-библиотеки — из ggml-образа
  `server-cuda13-b10438@sha256:bb81f3e4…6283`. Обновление движка = новый
  пин/тег/сорсы в `router/Dockerfile` + новые build-args +
  `docker compose build llama-swap`.

Решения — ADR-0012 (`docs/adr/0012-qwen4-basalt-strata-topology.md` — Qwen4:
basalt и Strata 0.2.28 вместо strata-ID), ADR-0009
(`docs/adr/0009-profile-free-three-model-topology.md`), ADR-0006
(`docs/adr/0006-single-endpoint-llama-swap-orchestrator.md`), ADR-0008
(`docs/adr/0008-strata-containerized-auto-swap.md`) и ADR-0007 (superseded,
первоисточник Qwen3.8-контракта); апгрейд NInfer — ADR-0011. Проверка на
живом железе — `docs/research/0014`–`0019`, Qwen4 — карта
`.scratch/qwen4-deployment/` (research 01–03, тикеты 06–14).

## Единый контракт

Конфигурация роутера: `router/config.yaml` (глобалы, on_startup-прелоад) +
`router/config.d/20-ninfer.yaml`, `40-qwen4-basalt.yaml`,
`50-qwen4-strata.yaml` (по одному движку на файл). Изменение любого из них
требует `docker compose restart llama-swap` (для правок `router/config.yaml`
подменой файла — `up -d --force-recreate`, см. «Команды»).

- Публичных ID три — `qwen3.8-27b`, `qwen4-35b-a3b-basalt`,
  `qwen4-35b-a3b-strata`; все три всегда видны в `/v1/models`.
  `status: unloaded` у записи — косметика llama-swap (hardcode v265 api.go);
  правдивое состояние — SSE `/api/events` или `/health` upstream-порта
  (ADR-0006).
- Старт: `hooks.on_startup` — прелоад `qwen3.8-27b` (~7.4 c), публичный ID есть
  сразу. Строки `[ERROR] failed to preload model qwen3.8-27b: status 404` в
  старте — косметика: у NInfer нет warmup-эндпоинта, прелоад при этом запускает
  и прогревает движок.
- `sendLoadingState: false` (issues/13, ADR-0006): баннер загрузки llama-swap
  стримится только в `delta.reasoning_content` — канал зашит в код, потребителей
  нет. Холодные старты: NInfer ~7.4 c, basalt 8–25 c, Strata 18–29 c.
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
  Безопасное подмножество — ADR-0006, `docs/research/0013`.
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
8–25 c, Strata 18–29 c); при `sendLoadingState: false` запрос молчит —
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

## Движок basalt (qwen4-35b-a3b-basalt)

- Одна карта (`--gpu 0`, `maxGpus: 1`), пак
  `/opt/models/Qwen4-35B-A3B-Basalt/Qwen4-35B-A3B-NVFP4.basalt` (46.2 ГБ,
  old-form: BF16-hc; пин main ≥ `97c1041` — фикс #1540, иначе теряется хвост
  промптов). Запуск: `basalt serve <pack> --gpu 0 --kv int8 --max-context
  262144 --vision dynamic --max-running 1 --alias … --host 127.0.0.1
  --port ${PORT}`; `env: LD_LIBRARY_PATH=/usr/local/cuda-13.3/lib64` (RPATH нет).
  Каталог `/opt/basalt/{bin,data,serve,tools,.venv}` — install root над
  бинарником. Health `/health`; `timings` в стриме; SIGTERM = останов.
- Замеры (2026-12-06, тикет 06): prefill 9.4k/10.5k/10.3k tok/s, TTFT
  4.3/14.3/24.5 s, decode 189/185/171 tok/s на 40k/150k/250k; верх контекста —
  259 968 prompt-токенов; GPU1 не задействована (min free 15 061 MiB).
  Холодный старт 8–25 c.

## Движок Strata 0.2.28 (qwen4-35b-a3b-strata)

- Обычный ребёнок llama-swap (ADR-0008); RAM-гейт в
  `router/strata/strata-launch.sh`: MemAvailable < 20 GiB → мгновенный отказ с
  причиной (fail fast), иначе `exec server.py`. Конфиг —
  `router/strata/strata-qwen4-q6.container.json` (абсолютные пути, host
  `0.0.0.0`).
- Прод-путь — Unsloth GGUF UD-Q6_K_XL: trunk-view `trunk40-q6.gguf` (28.3 ГБ) +
  `.strata`-пак экспертов `pack-q6` (782 МБ) + engram Q8_0 (21.8 ГБ) в
  `/opt/models/Qwen4-35B-A3B-GGUF/`; подготовка — идемпотентный
  `.scratch/qwen4-deployment/harness/init-qwen4-models.sh`. Запуск: `strata-q4
  --pack … --native trunk40-q6.gguf --native-dense-gguf … --ple-gguf engram-Q8_0
  --expert-profile /opt/strata/data/expert-profile-40x256.bin --expert-cache
  auto --prefill 4096 --max-context 262144 --kv int8 --gpu 0,1 --layer-split
  auto --vram-reserve-mib 1024 --spec 2`. Слои 0-22/23-39.
- Замеры (тикет 07): prefill 11.0k/10.6k/10.2k tok/s, TTFT 3.7/14.3/24.6 s,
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
./.scratch/qwen4-deployment/harness/init-qwen4-models.sh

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
- Портирование: NInfer TP=2 идёт по P2P; basalt Qwen4 — одна карта (P2P не
  нужен); Strata Qwen4 GGUF — layer split через PCIe (28.9 GB/s probe нашем
  хосте), P2P не используется.
- HWE-ядро не пинится: после обновления ядра пересобрать патченные модули
  (`./scripts/nvidia-p2p/rebuild-modules.sh`), прогнать
  `scripts/nvidia-p2p/p2p-verify.sh` и снять `p2p-snapshot.sh`.
- Красная линия «≥ 512 MiB свободной VRAM на дисплейной GPU1 под пиковой
  нагрузкой»: Qwen4-basalt её не трогает (~15 ГиБ свободно), Strata Q6 —
  минимум 1 186–1 460 MiB при 256K. NInfer-профиль под долгими диалогами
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