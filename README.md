# Локальный LLM-инференс

## Описание

Docker-стек локального инференса: точка входа `http://localhost:8080` —
трансформ-шов `model-hooks` (ADR-0010), за ним маршрутизатор llama-swap на
`127.0.0.1:8081`.
Два контейнера: `model-hooks` (`router/model-hooks/`, Go-шов, ADR-0010) — он
принимает публичный вход, и `llama-swap` (образ `llm-server/router:v265-capy0.16.11-qwen4`
из `router/Dockerfile`: llama-swap **v265**, NInfer TP=2 **v0.16.11**
(capy-flash), **basalt v0.8.0** `bb70ebecd4` и **Strata 0.2.28** `e654c31512`) —
маршрутизатор за швом; три OpenAI-совместимых model-ID — `qwen3.8-27b`
(NInfer TP=2), `qwen4-35b-a3b-basalt` (basalt v0.8.0, Qwen4 NVFP4, peer на
двух картах, ctx 1M) и `qwen4-35b-a3b-strata` (Strata 0.2.28 GGUF Q6_K_XL,
две карты). Движки —
дочерние процессы llama-swap, запускаемые через `cmd`;
они никогда не работают параллельно: резидентен ровно один бэкенд, а порядок
unload → start даёт дефолтная exclusive-группа v265. **Переключения как
отдельного действия нет** — запрос к любому из трёх ID сам приводит систему в
нужное состояние (ADR-0008, ADR-0009). Стек рассчитан на две RTX 5070 Ti
по 16 GiB (одна дисплейная) и 59 GiB RAM.

Решения зафиксированы в ADR-0006 (единый endpoint и контракт reasoning),
ADR-0008 (контейнерная Strata и автоматический swap; supersede механику
ADR-0007, который остаётся первоисточником размеров и контракта strata-ID)
и ADR-0009 (безпрофильная топология: llama.cpp и vLLM вынесены из роутера,
три прямые cmd-модели), ADR-0012 (Qwen4: basalt и Strata 0.2.28 вместо
strata-ID) и ADR-0013 (basalt v0.8.0: peer, nvfp4, ctx 1M, парковка
сессий); публичный вход занимает шов `model-hooks` (ADR-0010,
`router/model-hooks/`); проверка на живом железе — `docs/research/0014`–`0017`;
Qwen4 — ADR-0012/ADR-0013 и `docs/benchmarks.md`.

## Структура проекта

```text
llm-server/
├── docker-compose.yaml              # имя проекта llm-server, include роутера
├── AGENTS.md                        # контракт работы агента: архитектура, лимиты, команды
├── CONTEXT.md                       # доменный словарь (маршрутизатор, движок, model-ID, RAM-гейт…)
├── router/
│   ├── Dockerfile                   # образ llm-server/router:v265-capy0.16.11-qwen4:
│   │                                # llama-swap + NInfer + basalt + Strata 0.2.28
│   ├── docker-compose.yaml          # сервис llama-swap: порты, GPU, ulimits, RO-маунты
│   ├── config.yaml                  # глобалы, hooks.on_startup-прелоад
│   ├── config.d/
│   │   ├── 20-ninfer.yaml           # models.qwen3.8-27b (NInfer TP=2 v0.16.11)
│   │   ├── 40-qwen4-basalt.yaml     # models.qwen4-35b-a3b-basalt (basalt NVFP4)
│   │   └── 50-qwen4-strata.yaml     # models.qwen4-35b-a3b-strata (Strata Q6 GGUF)
│   ├── ninfer/
│   │   ├── qwen38-fixed-v22.5.jinja       # chat template v22.5, зашит в образ
│   │   └── README.md                      # происхождение, SHA-256, почему не из тарбола
│   ├── strata/
│   │   ├── strata-launch.sh         # лаунчер движка: RAM-гейт по MemAvailable, exec server.py
│   │   ├── strata-qwen4-q6.container.json # конфиг GGUF-пути Qwen4 (две карты)
│   ├── fetch-model.sh             # скачивание артефакта NInfer с проверкой SHA-256
│   ├── model-hooks/                       # трансформ-шов перед роутером (ADR-0010):
│   │   ├── main.go, stats.go, main_test.go,
│   │   │   go.mod, Dockerfile, README.md  #   код, юнит-тесты, образ, доки шва
│   │   ├── hooks.json                     #   конфиг: tool_choice→auto, effort по бюджету
│   │   ├── accept.sh                      #   приёмка на живом входе
│   │   ├── compose.patch                  #   патч роутер-композа: вход :8080 за швом
│   │   └── modelhooks-check.{sh,service,timer}  # ежедневная проверка + systemd-таймер
├── docs/
│   ├── adr/                         # ADR-0001…ADR-0013
│   ├── research/                    # отчёты 0001…0019 с замерами на живом железе
│   ├── benchmarks.md                # замеры движков через :8080 (llm-bench, P2P A/B)
│   ├── runbook-strata.md            # исторический ранбук Strata 0.1.45
│   ├── runbook-qwen4.md             # ранбук Qwen4 (basalt/Strata 0.2.28), откат
│   ├── NVIDIA_SETUP.md, NVIDIA_P2P.md   # драйвер, P2P, откаты и soak
│   ├── agents/                      # правила трекера issue, триаж-метки, доменные доки
│   ├── flowchart.md, sequence.md, states.md   # схемы работы
│   └── plans/                       # исторические планы прежних усилий
└── scripts/
    ├── nvidia-p2p/                  # rebuild-modules.sh, vanilla-backup.sh, p2p-verify.sh, p2p-snapshot.sh, soak.sh, bench.py
    ├── qwen4/                       # скрипты подготовки и замеров Qwen4
    └── port-forwarding-rules.ps1    # устарел, не используется
```

Прикладной код — один: Go-шов `model-hooks` (`router/model-hooks/`,
ADR-0010), юнит-тесты `main_test.go`; CI и линтинга нет. Остальной «код» —
Dockerfile, compose-файлы и конфигурации движков.

## Схемы работы

- [Схема работы роутера](./docs/flowchart.md) — от model-ID до запущенного движка,
  с RAM-гейтом Strata и порядком unload → start.
- [Последовательность запроса и свапа](./docs/sequence.md) — запрос к
  `qwen4-35b-a3b-strata` при резидентном NInfer: выгрузка, гейт, старт, прокси.
- [Состояния бэкендов роутера](./docs/states.md) — жизненный цикл резидентного
  бэкенда: свап, холодный старт, отказ гейта, PowerOff.

## Бенчмарки

- [Бенчмарки: три модели через :8080](./docs/benchmarks.md) — замеры
  prefill/decode бенч-набором llm-bench на реальном тексте (thinking off):
  `qwen3.8-27b`, `strata-iq3`, `strata-iq2` (исторический прогон 2026-11-17) и
  Qwen4 `qwen4-35b-a3b-basalt` / `qwen4-35b-a3b-strata` (2026-12-07);
  приёмка basalt v0.8.0 (2026-12-18: peer/nvfp4, ctx 1M, два потока).

## Используемые системы и инструменты

- Docker Engine 24+ и Docker Compose с поддержкой `include`.
- NVIDIA Container Toolkit (`nvidia-ctk`); две RTX 5070 Ti (sm_120), драйвер
  хоста — open-модули `615.71.09-p2p` форка `aikitoria/open-gpu-kernel-modules`
  (ADR-0005, `docs/NVIDIA_P2P.md`).
- llama-swap v265 — маршрутизатор и менеджер жизненного цикла движков; UI и API
  доступны через шов на `:8080` (не-`POST /v1/*` шов пересылает как есть), сам
  роутер опубликован на `127.0.0.1:8081`.
- NInfer TP=2 v0.16.11 (форк `ValerioDolci/capy-flash`, бывший `ninfer-tp2`,
  upstream `Neroued/ninfer`) — движок модели `qwen3.8-27b`.
- basalt **v0.8.0** (`jesdga95/basalt`, форк Strata) — движок Qwen4-35B-A3B
  в peer-режиме на двух картах (официальный NVFP4-пак, `nvfp4` KV).
- Strata 0.2.28 (`Niko1221/Strata`) — движок Qwen4 GGUF-пути (две карты);
  собирается в образ из checkout `/opt/strata-0.2.28`.
- OpenCode v2 — основной потребитель API (`providers.llama-swap` и
  `providers.self-hosted` в `~/.config/opencode/opencode.jsonc`).

Версии пинов и контрольные суммы архивов — в build-args
`router/docker-compose.yaml` и `router/Dockerfile`.

## Источники данных

### Входы

| Источник | Описание | Путь на хосте (RO-маунт в контейнер) |
| :--- | :--- | :--- |
| Артефакт NInfer | `Feyd89/Qwen3.8-27B-QUASAR-QAT-nvfp4-NInfer`, 19.18 GB, скачивается `./router/fetch-model.sh` с проверкой SHA-256 | `/opt/models/Qwen3.8-27B-QUASAR-QAT-nvfp4-NInfer/qwen3_8_27b_quasar_nvfp4_dflash2.ninfer` → `/models/…` |
| Артефакт basalt (прод) | `Qwen4-35B-A3B-NVFP4.basalt` (34.4 ГБ, официальный NVFP4, SHA-256 `09bc931b…07c0`) | `/opt/models/Qwen4-35B-A3B-Basalt-20261215/` → `/models/…` |
| Артефакт basalt (прежний) | `Qwen4-35B-A3B-NVFP4.basalt` (46.2 ГБ, old-form) — сохранён для отката | `/opt/models/Qwen4-35B-A3B-Basalt/` → `/models/…` |
| Strata Q6 (Qwen4) | `prepared/trunk40-q6.gguf` (28.3 ГБ) + `prepared/pack-q6/` (782 МБ), engram `Q8_0` (21.8 ГБ); подготовка — `scripts/qwen4/init-qwen4-models.sh` | `/opt/models/Qwen4-35B-A3B-GGUF/` → `/models/…` |
| Expert-profile Qwen4 | нейтральный 40×256 STRP-профиль (генерируется в образе) | `/opt/strata/data/expert-profile-40x256.bin` |
| Конфиги и лаунчер Strata | контейнерная копия конфига Qwen4 и лаунчер с RAM-гейтом | `router/strata/` → `/app/strata/` |

Модели и артефакты в Git не добавляются; маунты весов — read-only
(`/opt/models:/models:ro`); единственный rw-маунт — `/opt/models/cache`
(дисковый ярус кэша разговоров basalt).

### Выходы

| Файл | Описание | Путь |
| :--- | :--- | :--- |
| Лог роутера и движков | старт/останов движков, decode- и admission-строки Strata, причины отказов RAM-гейта | stdout контейнера: `docker logs llama-swap` |
| Файл-лог движка Strata Qwen4 | внутренний лог движка (маунта на хост нет) | `docker exec llama-swap cat /opt/strata/strata-qwen4-strata.log` |
| Дисковый кэш разговоров basalt | парковки сессий `<hex>-<hex>.bcs` (бюджет 64 ГиБ, очередь записи 8 ГиБ) | `/opt/models/cache/` (rw-маунт в контейнер) |
| Снапшот P2P-настроек | бэкап GRUB и патченных модулей | `scripts/nvidia-p2p/p2p-snapshot.sh` |

## Работа с автоматизацией

### Установка

1. Docker Engine 24+ с Compose, поддерживающим `include`; NVIDIA Container
   Toolkit; драйвер хоста — патченные open-модули `615.71.09-p2p`
   (`docs/NVIDIA_P2P.md`, без них NInfer TP=2 работает на host-staged copies).
2. Две GPU по 16+ GiB VRAM и ~59 GiB RAM. Qwen4-basalt v0.8.0 в peer-режиме
   занимает обе карты (~13.5 GiB GPU0 + ~12.9 GiB GPU1) и ~6.1 GiB RAM;
   Strata Q6 — pinned RAM/SSD-тир
   экспертов, RAM-гейт 20 GiB — двух тяжёлых бэкендов одновременно не хватает,
   отсюда последовательный доступ.
3. Артефакты моделей на хосте (см. «Источники данных»):
   `./router/fetch-model.sh` для NInfer, `/opt/models/Qwen4-35B-A3B-Basalt-20261215/`
   (прод-пак; прежний `/opt/models/Qwen4-35B-A3B-Basalt/` — для отката)
   и `Qwen4-35B-A3B-GGUF/prepared/` (скрипт `init-qwen4-models.sh`).
4. Сборка образа: `docker compose build llama-swap` (образ ~6.3 GB).
   Стадии сборки берут исходники из additional contexts
   `strata-src=/opt/strata-0.2.28` (Strata), `qwen4-tokenizer` (HF-набор
   токенайзера Qwen4) и git-пин basalt; `CUDA_ARCHITECTURES=120`.

### Настройка

- Параметры движков — только в `router/config.d/` (секции `cmd`), глобалы и
  `hooks.on_startup`-прелоад — в `router/config.yaml`, контейнерные настройки
  Strata — в `router/strata/*.container.json`.
- Любая правка требует `docker compose restart llama-swap`. Исключение:
  `router/config.yaml` смонтирован одиночным файлом — если редактор заменил
  файл (rename), инод меняется и `restart` видит старое содержимое; тогда
  `docker compose up -d --force-recreate llama-swap`. `config.d/` и
  `router/strata/` смонтированы директориями — там достаточно `restart`.
- `ulimits.memlock: -1` в `router/docker-compose.yaml` обязателен: без него
  Strata падает на mlock экспертов.
- Публикация порта: `8080:8080` публикует шов `model-hooks` на **всех**
  интерфейсах хоста, `llama-swap` опубликован только на петле хоста
  (`127.0.0.1:8081:8080`) — снаружи виден один шов. Аутентификации нет ни там,
  ни там — доступ снаружи ограничивается сетью хоста (LAN/файрвол). Это
  осознанное решение: три ID должны быть доступны по локальной сети. Если нужен
  только сам хост — `"127.0.0.1:8080:8080"` у сервиса `model-hooks`; если нужен
  один LAN-интерфейс — публикация на конкретном адресе
  (`"192.168.17.69:8080:8080"`). API считается открытым для любой машины,
  которой разрешён доступ к порту: агентные клиенты получают право запускать
  инструменты на хосте.

### Запуск

```bash
docker compose up -d --wait --wait-timeout 1800
docker compose logs -f llama-swap
```

Сервисы `llama-swap` и `model-hooks` (шов, ADR-0010) поднимаются всегда:
compose-профилей у них нет. Старт:
`hooks.on_startup` прелоадит `qwen3.8-27b` (~7.4 c), публичные ID доступны
сразу. Строки `[ERROR] failed to preload model qwen3.8-27b:
status 404` в стартовом логе — косметика: у NInfer нет warmup-эндпоинта,
прелоад при этом запускает и прогревает движок (ADR-0006).

Проверка после старта:

```bash
curl -s http://localhost:8080/v1/models | tr ',' '\n' | grep '"id"'   # три ID
```

Правдивое состояние бэкендов — SSE `/api/events` или `/health` upstream-порта;
профилей больше нет, профильный эндпоинт пуст (ADR-0009).

### Ежедневная проверка шва

`modelhooks-check.timer` (юниты и скрипт — `router/model-hooks/`): ежедневно в
09:30 MSK проверяет живой шов на `:8080`, дельты его счётчиков решений и окно
«до/после» по `bifrost.logs` на nas — принуждающие `400`, текстовые tool-calls
в ответах и `finish_reason: length`. История — `~/monitoring/modelhooks-check.tsv`,
смысл проверок — `router/model-hooks/README.md`.

## Публичный контракт

### Три model-ID

| ID | Имя в UI | Движок | Артефакт | Контекст | Reasoning-словарь |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `qwen3.8-27b` | Qwen 3.8 27b NVFP4 | NInfer TP=2 v0.16.11 | `.ninfer` (QUASAR-QAT NVFP4 + DFlash2-драфтер) | 196608 | `none\|minimal\|low\|medium\|high\|xhigh\|max\|adaptive` (`high`/`max`/`adaptive`→`xhigh`, `minimal`→`low`) |
| `qwen4-35b-a3b-basalt` | Qwen4 35B A3B NVFP4 (basalt) | basalt v0.8.0 `bb70ebecd4` | `.basalt` NVFP4 (34.4 ГБ, 20261215) | 1048576 | `none\|low\|medium\|high\|max` (`xhigh`=max, `off`=none) |
| `qwen4-35b-a3b-strata` | Qwen4 35B A3B Q6_K_XL (strata) | Strata 0.2.28 (0.1.75.0) | UD-Q6_K_XL trunk+pack, engram Q8_0 | 262144 | `off\|low\|high\|xhigh` (`medium`→high) |

Колонка «Имя в UI» — поле `name` в конфиге llama-swap, видно в UI и
`/v1/models`; публичный ID при этом нигде не меняется.

Все три ID принимают текст; vision — у NInfer (`--vision` на плате без
дисплея) и basalt (`--vision dynamic`); у strata-ID vision требует `--vision` +
`strata-vision` (в текущем конфиге не включён — текст работает, картинка даёт
400). Tool calls поддерживают все три; forced `tool_choice`
(auto/required/named) исполняется движками, шов на Qwen4 тело не правит.

Все три ID всегда видны в `/v1/models` (404-ловушек прежней пин-схемы больше
нет). `status: unloaded` у записи — косметика llama-swap (hardcode v265);
правдивое состояние — SSE `/api/events` или `/health` upstream-порта.

### Reasoning

Режим задаёт клиент, серверного мнения нет: голый ID отдаёт дефолт chat
template v22.5 (thinking + `medium` без системной инструкции у NInfer,
`docs/research/0018`).

| Цель | Что слать клиент | `qwen3.8-27b` | `qwen4-35b-a3b-basalt` | `qwen4-35b-a3b-strata` |
| :--- | :--- | :--- | :--- | :--- |
| выключить thinking | `chat_template_kwargs: {"enable_thinking": false}` | да | да | да (или top-level `none`) |
| уровень reasoning | `reasoning_effort` из словаря движка | `none\|minimal\|low\|medium\|high\|xhigh\|max\|adaptive` | `none\|low\|medium\|high\|max` | `off\|low\|high\|xhigh` |
| невалидное значение | — | `400` | `400` | `400` |

Нюансы Qwen4: поле `model` в ответе — alias из конфига, llama-swap его не
переписывает; `structured output + tools` у basalt/strata возвращает 200
(у llama.cpp было бы 400); `reasoning_effort` числом — 400 у basalt/strata;
`logit_bias` — 400 у basalt. llama.cpp в прод не идёт (эталон — тикет 08
карты `qwen4-deployment`).

### Sampling

Серверный дефолт движка, клиентские поля его перекрывают: у NInfer —
mode-aware пресет движка (thinking `1.0/0.95/20/0/0`, non-thinking
`0.7/0.80/20/0/1.5`), у Strata — пресет движка, у basalt v0.8.0 — гайдовский
thinking-набор как дефолт движка, non-thinking-набор — на стороне клиента
(например `compat.extraBody` у omp). llama-swap правит тело запроса только
`stripParams: repetition_penalty` (на всех трёх).

Безопасное подмножество (работает на NInfer и Strata; полная таблица —
ADR-0006, сводка — `docs/research/0013`): `temperature` `[0,1]`,
`top_p` `(0,1]`, `top_k` `1..20` (не 0), `min_p` `[0,1]`,
`presence_penalty`/`frequency_penalty` `[-2,2]`, `seed`, `max_tokens ≥ 1`,
`reasoning_effort` из словаря движка, `chat_template_kwargs.{enable_thinking,
preserve_thinking}` (bool).

Непереносимо: `repetition_penalty` (стрипается), `top_k: 0`,
`reasoning_effort` вне словаря, NInfer-несовместимые фичи (`response_format: json_object`,
`logit_bias`, `logprobs`, `strict`, `parallel_tool_calls: false`, named tool
choice).

Старые публичные ID (`qwen3.8`, `qwen3.8-27b-instruct`, `-chat-*`/`-agent-*`,
`ornith-9b*`) удалены без backcompat-алиасов (ADR-0002, ADR-0004, ADR-0006).

## Переключение движков и холодный старт

Отдельного действия переключения нет: выбор ID в клиенте или в UI llama-swap
(`http://localhost:8080`) и есть переключение. Конкурентный запрос, пришедший
во время свапа, отвечает 200 с ожиданием (FIFO-сериализация v265).

Первый запрос после свапа платит холодную загрузку весов; при
`sendLoadingState: false` он молчит без in-stream баннера — индикатор только в
логах контейнера (ADR-0006, `docs/runbook-strata.md`).

| Бэкенд | Холодный старт (платит первый запрос) |
| :--- | :--- |
| NInfer `qwen3.8-27b` | ~6–7 c (прелоадится на старте контейнера) |
| basalt `qwen4-35b-a3b-basalt` | ~7–16 c (веса 6.8–9.9 c) |
| Strata `qwen4-35b-a3b-strata` | 18–29 c |

При отказе (нехватка RAM, сбой движка) strata-ID даёт быстрый `500 upstream
command exited prematurely` с точной причиной в логах контейнера (у Qwen4 —
`strata: RAM gate: need 20GiB, MemAvailable …`); ретраев нет по дизайну —
освободить память или повторить запрос.

## Бэкенды, выключенные из роутера

llama.cpp (пин b10438) и vLLM выключены из роутера и из образа (ADR-0009):
движок и его конфиг удалены, каталог `vllm/` снесён; модели хоста
(`/opt/models/Qwen3.8-27B-NVFP4-MTP-GGUF/`, `/opt/models/Qwen3.8-27B-NVFP4/`)
сохранены. История — в git-истории репозитория, ADR-0009 и
`docs/research/0015`.

## Движок NInfer TP=2

Релиз `capy-flash v0.16.11` (бывший `ninfer-tp2`; upstream `Neroued/ninfer`),
SHA-256 архива зафиксирован и проверяется на сборке. Апгрейд с v0.4.6 (ADR-0011)
принёс salvage-парсер tool-calls (классы
F1/F2 больше не отдают весь ответ текстом), фиксы context cache и серверный
reasoning effort. Артефакт — рекомендованный разработчиком
`Feyd89/Qwen3.8-27B-QUASAR-QAT-nvfp4-NInfer` (19.18 GB): QUASAR-QAT NVFP4,
17.0 GiB весов, DFlash2-драфтер, Vision и MTP; прежний glfenix-артефакт
остаётся на диске как точка отката.

Профиль движка — upstream `--profile 27b`: `--tp 2 --devices 0,1`, KV `int8`,
`--max-context 196608`, `--device-state-slots 4`, `--max-concurrency 1`,
`--vision --vision-device 0 --max-vision-tokens 4096`,
`--host-state-slots 8 --host-kv-mib 8192`, `--prefill-chunk 2048`. Для
артефакта с компонентом `dflash2` и без явного `--spec` профиль сам подставляет
`--spec dflash2 --draft-tokens 7 --lm-head-draft`. Наши явные флаги:
`--host 127.0.0.1 --port ${PORT} --model-id qwen3.8-27b`,
`--chat-template /opt/ninfer/chat_templates/qwen3_8_fixed_v22.5.jinja`
(принимает роль `developer` и Responses `instructions`, дефолт `medium`),
`--default-max-tokens 16384`,
`--pending-timeout-ms 600000`. `ninfer-serve` отклоняет запрос, если
`request.model` не равен `--model-id`; у записи имя совпадает с
`--model-id qwen3.8-27b`, так что `useModelName` не нужен. Публичное
display-имя модели (поле `name` в конфиге; видно в UI llama-swap и
`/v1/models`) — `Qwen 3.8 27b NVFP4`. Пер-модельный `env` обязан ставить
`/opt/ninfer/lib` первым в `LD_LIBRARY_PATH` (своего RPATH у бинарника нет,
иначе подхватится `libcudart.so.13` из CUDA 13.3).

Одиночный запрос достигает 196608 токенов контекста; промпт сверх ёмкости
отклоняется чистым `400 context_length_exceeded`. Откат DFlash2 к MTP — правка
`cmd` на `--spec mtp --draft-tokens 3` и `docker compose restart llama-swap`,
без пересборки образа. Разбор — `docs/research/0017`, решения — ADR-0011
(и исторический ADR-0003).

## Движок Strata (Qwen4 GGUF) — `qwen4-35b-a3b-strata`

Strata 0.2.28 (движок 0.1.75.0) как ребёнок llama-swap (ADR-0008, ADR-0012):
обычный `cmd`-бэкенд, автостарт по запросу, останов — вытеснением или
PowerOff (SIGTERM, graceful QUIT). `cmd` исполняется без shell, поэтому
RAM-гейт живёт в лаунчере `router/strata/strata-launch.sh`: MemAvailable
< 20 GiB → мгновенный отказ с причиной, иначе `exec server.py`. В образе
четыре программы: `strata` (flash_next, задел), `strata` q4_lite (GGUF-путь
— наш), `strata-q4-lite` (.strata-паки, в прод не идут) и `strata-vision`.

Артефакт прод-пути — Unsloth UD-Q6_K_XL: trunk-view `trunk40-q6.gguf`
(40 слоёв, MTP вынут) + `.strata`-пак экспертов (`pack-q6`, подготовлены
`qwen4_split_gguf.py` + `iq_pack.py`) + engram Q8_0 (`--ple-gguf`). Запуск:
`--gpu 0,1 --layer-split auto --kv int8 --max-context 262144 --spec 2`,
слои 0-22/23-39 по двум картам. Холодный старт 18–29 c.

`.strata`-паки Balanced/Ultra (одна карта, 2.4k prefill, 250K не держит) и
llama.cpp в прод не идут (замеры — `docs/benchmarks.md`, решение — ADR-0012).
Баланс памяти: min free GPU1 1.2–1.5 GiB при 256K
(красная линия 512 MiB), pinned-эксперты + PLE на SSD. Логи — stdout
контейнера и файл-лог движка внутри него (`docs/runbook-qwen4.md`).

## Движок basalt v0.8.0 (Qwen4 NVFP4) — `qwen4-35b-a3b-basalt`

basalt v0.8.0 (форк Strata, тег `v0.8.0` = `bb70ebecd4`) — движок Qwen4 в
peer-режиме на двух картах: `--gpu 0,1 --gpu-mode peer --peer-reserve-mib
1024 --kv nvfp4 --max-context 1048576 --reasoning-budget-tokens 262144
--vision dynamic --max-running 2 --ple-io direct --ram-reserve-mib
10240`. Потолок вывода по гайду Qwen4: reasoning 262144 — дефолтный потолок
движка, final response (≤ 131072) — на стороне клиентов (`max_tokens`;
ADR-0013, дополнение). Main — недисплейная GPU0, peer —
дисплейная GPU1. Официальный NVFP4-пак `.basalt` (34.4 ГБ, 20261215):
DFlash 2 и динамический vision-энкодер (sidecar `basalt-vision`); старый
old-form пак 46.2 ГБ сохранён на диске для отката. `--gpu-plan` на 1048576
даёт `fits` (все 10 240 экспертов в VRAM, два слота); запасной `--kv int8`
— 677888 при двух слотах.

Парковка сессий: RAM-ярус 28 GiB / 14 разговоров, порог свободной RAM
10 GiB, дисковый ярус 64 GiB в rw-маунте `/opt/models/cache` — сессии
переживают перезапуск движка без полного prefill. Каталог
`/opt/basalt/{bin,data,serve,tools,.venv}` — бинарник ищет install root над
собой. Приёмка 2026-12-18: два потока по 262 485 токенов — prefill
9.7/10.3 c, TTFT 10.4/20.1 c; 1M-промпт — needle на ~524k, decode
67.2 tok/s; min free GPU1 721–734 MiB, GPU0 635–657 MiB
(`docs/benchmarks.md`, ADR-0013).

## Диагностика и красные линии

Пошаговый ранбук отказов (таблица типовых симптомов, логи, контейнерные
операции) — `docs/runbook-strata.md`. Быстрый путь:

```bash
docker logs --tail 200 llama-swap
nvidia-smi --query-gpu=index,memory.free --format=csv,noheader
free -m
```

- Красная линия VRAM: ≥ 512 MiB свободной VRAM на дисплейной GPU1 под пиковой
  нагрузкой. Приёмка basalt v0.8.0 (2026-12-18, peer, ctx 1M) держала минимум
  721 MiB на GPU1 и 635 MiB на GPU0; верификационный цикл автомата — минимум
  710 MiB; на NInfer-профиле
  под долгими диалогами в device-state слотах + 90k-префиллами зафиксирован
  провал до 19 MiB — нарушение принято как документированный регресс текущего
  профиля (`docs/research/0010`, H10; `docs/adr/0005`). Запас над линией мал —
  следить за свободной VRAM при любом изменении профиля.
- RAM: постоянного свопа быть не должно; транзиентные si/so-всплески 2–3 c на
  старте iq3 — норма.
- После ребута или обновления ядра — `scripts/nvidia-p2p/p2p-verify.sh`
  (пересборка модулей: `scripts/nvidia-p2p/rebuild-modules.sh`).

## Ручной smoke-набор

Юнит-тесты есть только у шва (`go test ./…` в `router/model-hooks/`);
проверка роутера и движков после смены конфига или версии — руками
(верификационные проходы — `docs/research/0014`, `0015`).
Минимальный прогон:

```bash
# листинг
curl -s http://localhost:8080/v1/models

# каждый ID: обычный ответ, reasoning, tools, холодный старт после свапа
curl -s http://localhost:8080/v1/chat/completions -H 'Content-Type: application/json' \
  -d '{"model":"qwen3.8-27b","messages":[{"role":"user","content":"Привет"}],"max_tokens":200}'
curl -s http://localhost:8080/v1/chat/completions -H 'Content-Type: application/json' \
  -d '{"model":"qwen4-35b-a3b-basalt","messages":[{"role":"user","content":"Привет"}],"reasoning_effort":"low","max_tokens":200}'
curl -s http://localhost:8080/v1/chat/completions -H 'Content-Type: application/json' \
  -d '{"model":"qwen4-35b-a3b-strata","messages":[{"role":"user","content":"Привет"}],"max_tokens":200}'
```

Каждая смена версии движка Strata — новая точка калибровки: сверять decode и
admission с нормами `docs/research/0016` и прогонять длинный русскоязычный
ответ (риски CJK-коллапса, обрыва внутри `</think>` и деградаций #1944-типа).
Для strata-ID задавать `max_tokens` с запасом ≥ 12–16K.

## Что не проверено (открытое)

- Качество ответов: систематического бенчмарка трёх ID на задачах
  программирования нет.
- NInfer: приём DFlash2-драфта и decode на QUASAR-QAT-артефакте, минимум
  свободной VRAM на профиле `27b`, качество QUASAR-QAT против прежнего
  glfenix-артефакта (`docs/research/0017`).
- Воспроизводимость сборки Strata: Dockerfile берёт исходники из checkout
  `/opt/strata` и не фиксирует Git-коммит; версия и хеш исходников
  (`"version": "0.1.45"`, `"src": "b95137167bd9b751"`) попадают только в
  `engine/BUILD.json` собранного образа. Две сборки с одной меткой могут
  содержать разный код, если checkout обновился; SHA-256 модельных артефактов
  Strata тоже не проверяются (проверяются архивы llama-swap и NInfer и артефакт
  NInfer при скачивании).
- Сетевая экспозиция: `8080` опубликован на всех интерфейсах без аутентификации
  (см. «Настройка»).

## Управление

```bash
# Роутер (NInfer + basalt + Strata Qwen4; сервис без compose-профилей)
docker compose up -d --wait --wait-timeout 1800
docker compose logs -f llama-swap
docker compose restart llama-swap       # после правок router/config*.yaml и router/strata/*
docker compose up -d --force-recreate llama-swap   # после подмены router/config.yaml
docker compose build llama-swap         # после смены пинов/исходников движков в router/Dockerfile
docker compose down --remove-orphans

# Шов model-hooks (ADR-0010)
docker compose build model-hooks        # после смены кода шва
docker compose restart model-hooks
docker kill -s HUP model-hooks          # перечитывание hooks.json без пересборки
./router/model-hooks/accept.sh          # приёмка на живом входе
# ежедневная проверка — юниты modelhooks-check.{service,timer} (router/model-hooks/)

# Скачивание артефакта NInfer с проверкой SHA-256
./router/fetch-model.sh
```

## Контакты

### Разработчик

- [Dmitrii Samoilenko](mailto:dimsamoylenko@gmail.com)
