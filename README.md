# Локальный LLM-инференс

## Описание

Docker-стек локального инференса: точка входа `http://localhost:8080` —
маршрутизатор llama-swap v265. Публичный контракт — один model-ID
`qwen4-35b-a3b-basalt`: Qwen4-35B-A3B NVFP4 на движке basalt v0.8.0, peer на
двух картах (GPU0 main + GPU1 peer), контекст 1M. Движок — дочерний процесс
llama-swap, запускаемый через `cmd`, и ровно один: NInfer (`qwen3.8-27b`) и
Strata (`qwen4-35b-a3b-strata`) выведены, шов `model-hooks` удалён, llama-swap
снова занимает публичный порт (ADR-0014). Прелоад basalt на старте
(`hooks.on_startup`) держит модель резидентной; ручных переключений нет.
Стек рассчитан на две RTX 5070 Ti по 16 GiB (одна дисплейная) и 59 GiB RAM.

Решения зафиксированы в ADR-0014 (basalt — единственная модель, шов удалён),
ADR-0013 (basalt v0.8.0: peer, nvfp4, ctx 1M, парковка сессий), ADR-0006
(единый endpoint и контракт reasoning) и ADR-0009 (безпрофильная топология:
прямые `cmd`-модели в дефолтной exclusive-группе). Исторические решения —
ADR-0008, ADR-0010, ADR-0011, ADR-0012 (superseded ADR-0014); проверка на
живом железе — `docs/research/0014`–`0021`, замеры — `docs/benchmarks.md`.

## Структура проекта

```text
llm-server/
├── docker-compose.yaml              # имя проекта llm-server, include роутера и embeddings
├── AGENTS.md                        # контракт работы агента: архитектура, лимиты, команды
├── CONTEXT.md                       # доменный словарь (маршрутизатор, движок, model-ID…)
├── router/
│   ├── Dockerfile                   # образ llm-server/router:v265-basalt0.8.0:
│   │                                # llama-swap + basalt v0.8.0
│   ├── docker-compose.yaml          # сервис llama-swap: порт 8080, GPU, ulimits, RO-маунты
│   ├── config.yaml                  # глобалы, hooks.on_startup-прелоад basalt
│   └── config.d/
│       └── 40-qwen4-basalt.yaml     # models.qwen4-35b-a3b-basalt (basalt NVFP4)
├── docs/
│   ├── adr/                         # ADR-0001…ADR-0014 (история + действующие)
│   ├── research/                    # исследовательские отчёты и замеры на живом железе
│   ├── benchmarks.md                # замеры basalt v0.8.0 (актуальная приёмка)
│   ├── runbook-qwen4.md             # ранбук basalt: операции, ресурсы, откат
│   ├── NVIDIA_SETUP.md, NVIDIA_P2P.md   # драйвер, P2P, откаты и soak
│   ├── agents/                      # правила трекера issue, триаж-метки, доменные доки
│   └── flowchart.md, sequence.md, states.md   # схемы работы
├── scripts/
│   ├── nvidia-p2p/                  # rebuild-modules.sh, vanilla-backup.sh, p2p-verify.sh, p2p-snapshot.sh, soak.sh, bench.py
│   └── qwen4/                       # харнесс замеров Qwen4 (basalt standalone)
└── embeddings/                      # отдельный CPU-сервис эмбеддингов Hindsight
```

Прикладного кода сервиса в репозитории нет: только Dockerfile, compose-файлы,
конфигурации движка и скрипты; CI и линтинга нет.

## Схемы работы

- [Схема работы роутера](./docs/flowchart.md) — от model-ID до запущенного
  движка basalt, с прелоадом и холодным стартом.
- [Последовательность запроса](./docs/sequence.md) — первый запрос после
  старта контейнера: прелоад, health-check, прокси.
- [Состояния движка](./docs/states.md) — жизненный цикл basalt: прелоад,
  готовность, PowerOff.

## Бенчмарки

- [Бенчмарки basalt v0.8.0](./docs/benchmarks.md) — приёмка 2026-12-18:
  два потока по 262 485 токенов, 1M-промпт (needle на ~524k), prefill/decode,
  VRAM-минимумы. Замеры выведенных движков — в git-истории и
  `docs/research/0017/0019/0021`.

## Используемые системы и инструменты

- Docker Engine 24+ и Docker Compose с поддержкой `include`.
- NVIDIA Container Toolkit (`nvidia-ctk`); две RTX 5070 Ti (sm_120), драйвер
  хоста — open-модули `615.71.09-p2p` форка `aikitoria/open-gpu-kernel-modules`
  (ADR-0005, `docs/NVIDIA_P2P.md`). Патченный драйвер остаётся на хосте после
  вывода NInfer; его применимость к basalt peer отдельно не проверялась.
- llama-swap v265 — маршрутизатор и менеджер жизненного цикла движка; UI и
  API доступны на `:8080`.
- basalt **v0.8.0** (`jesdga95/basalt`, форк Strata) — движок Qwen4-35B-A3B
  в peer-режиме на двух картах (официальный NVFP4-пак, `nvfp4` KV, vision).
- OpenCode v2 — основной потребитель API (`providers.llama-swap` и
  `providers.self-hosted` в `~/.config/opencode/opencode.jsonc`).

Версии пинов и контрольные суммы архивов — в build-args
`router/docker-compose.yaml` и `router/Dockerfile`.

## Источники данных

### Входы

| Источник | Описание | Путь на хосте (RO-маунт в контейнер) |
| :--- | :--- | :--- |
| Артефакт basalt (прод) | `Qwen4-35B-A3B-NVFP4.basalt` (34.4 ГБ, официальный NVFP4, SHA-256 `09bc931b…07c0`) | `/opt/models/Qwen4-35B-A3B-Basalt-20261215/` → `/models/…` |
| Артефакт basalt (прежний) | `Qwen4-35B-A3B-NVFP4.basalt` (46.2 ГБ, old-form) — сохранён для отката | `/opt/models/Qwen4-35B-A3B-Basalt/` → `/models/…` |
| Токенизатор Qwen4 (замеры) | HF-набор для сборки чанков llm-bench; движку не нужен | `/opt/models/Qwen4-35B-A3B-Strata/tokenizer/` |
| Веса выведенных движков | NInfer и Strata-артефакты остаются на диске как история/откат; в стеке не используются | `/opt/models/Qwen3.8-*`, `/opt/models/Qwen4-35B-A3B-GGUF/` |

Модели и артефакты в Git не добавляются; маунты весов — read-only
(`/opt/models:/models:ro`); единственный rw-маунт — `/opt/models/cache`
(дисковый ярус кэша разговоров basalt).

### Выходы

| Файл | Описание | Путь |
| :--- | :--- | :--- |
| Лог роутера и движка | старт/останов basalt, decode- и admission-строки, причины отказов | stdout контейнера: `docker logs llama-swap` |
| Дисковый кэш разговоров basalt | парковки сессий `<hex>-<hex>.bcs` (бюджет 64 ГиБ, очередь записи 8 ГиБ) | `/opt/models/cache/` (rw-маунт в контейнер) |
| Снапшот P2P-настроек | бэкап GRUB и патченных модулей | `scripts/nvidia-p2p/p2p-snapshot.sh` |

## Работа с автоматизацией

### Установка

1. Docker Engine 24+ с Compose, поддерживающим `include`; NVIDIA Container
   Toolkit; драйвер хоста — патченные open-модули `615.71.09-p2p`
   (`docs/NVIDIA_P2P.md`).
2. Две GPU по 16+ GiB VRAM и ~59 GiB RAM. basalt v0.8.0 в peer-режиме
   занимает обе карты (~13.5 GiB GPU0 + ~13 GiB GPU1) и ~6.1 GiB RAM.
3. Артефакты моделей на хосте (см. «Источники данных»):
   `/opt/models/Qwen4-35B-A3B-Basalt-20261215/` (прод-пак) и
   `/opt/models/Qwen4-35B-A3B-Basalt/` (прежний пак для отката).
4. Сборка образа: `docker compose build llama-swap` (стадия basalt-build,
   git-пин v0.8.0; `CUDA_ARCHITECTURES=120` захардкожен в стадии). Размер
   готового образа — в `docker images llm-server/router:v265-basalt0.8.0`.

### Настройка

- Параметры движка — только в `router/config.d/40-qwen4-basalt.yaml` (секция
  `cmd`), глобалы и `hooks.on_startup`-прелоад — в `router/config.yaml`.
- Любая правка требует `docker compose restart llama-swap`. Исключение:
  `router/config.yaml` смонтирован одиночным файлом — если редактор заменил
  файл (rename), инод меняется и `restart` видит старое содержимое; тогда
  `docker compose up -d --force-recreate llama-swap`. `config.d/` смонтирован
  директорией — там достаточно `restart`.
- `ulimits.memlock: -1` в `router/docker-compose.yaml` обязателен: basalt
  держит page-locked RAM под парковку разговоров и checkpoint-pool.
- basalt отвечает на loopback-имена, IP-`Host` и имя машины
  (`--allowed-host dimmy-server` в `cmd`); прочие `Host` получают `403`
  (DNS-rebinding guard движка).
- Публикация порта: `8080:8080` публикует llama-swap на **всех** интерфейсах
  хоста. Аутентификации нет — доступ снаружи ограничивается сетью хоста
  (LAN/файрвол). Это осознанное решение: ID должен быть доступен по локальной
  сети. Если нужен только сам хост — `"127.0.0.1:8080:8080"`; если нужен один
  LAN-интерфейс — публикация на конкретном адресе
  (`"192.168.17.99:8080:8080"`). API считается открытым для любой машины,
  которой разрешён доступ к порту: агентные клиенты получают право запускать
  инструменты на хосте.

### Запуск

```bash
docker compose up -d --wait --wait-timeout 1800
docker compose logs -f llama-swap
```

Сервис `llama-swap` поднимается всегда: compose-профилей нет. Старт:
`hooks.on_startup` прелоадит `qwen4-35b-a3b-basalt` (7–16 c), публичный ID
есть сразу, первый запрос не платит загрузку. У basalt есть `/health`,
поэтому косметической 404-строки прелоада (как у прежнего NInfer) нет.

Проверка после старта:

```bash
curl -s http://localhost:8080/v1/models | tr ',' '\n' | grep '"id"'   # один ID
```

Правдивое состояние движка — SSE `/api/events` или `/health` upstream-порта;
`status: unloaded` в `/v1/models` — косметика v265 (hardcode).

## Публичный контракт

### Один model-ID

| ID | Имя в UI | Движок | Артефакт | Контекст | Reasoning-словарь |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `qwen4-35b-a3b-basalt` | Qwen4 35B A3B NVFP4 (basalt) | basalt v0.8.0 `bb70ebecd4` | `.basalt` NVFP4 (34.4 ГБ, 20261215) | 1048576 | `none\|low\|medium\|high\|max` (`xhigh`=max, `off`=none) |

Колонка «Имя в UI» — поле `name` в конфиге llama-swap, видно в UI и
`/v1/models`; публичный ID при этом нигде не меняется. ID принимает текст и
изображения (`--vision dynamic`), tool calls (`auto`/`required`/именованный) и
structured output, в том числе вместе с tools.

Удалённые ID `qwen3.8-27b` и `qwen4-35b-a3b-strata` (ADR-0014), как и более
старые `qwen3.8`, `-instruct`, алиасы `-chat-*`/`-agent-*`, `ornith-9b*`,
`strata-iq3`/`strata-iq2` (ADR-0002/0004/0006/0012), в контракт не входят и
алиасов не имеют. Внешние конфиги клиентов (omp, opencode, bifrost) чистятся
отдельным шагом вне этого репозитория; Hindsight уже использует basalt-ID.

### Reasoning

Режим задаёт клиент, серверного мнения нет: голый ID отдаёт дефолт движка
(thinking-набор Qwen4).

| Цель | Что слать клиент | `qwen4-35b-a3b-basalt` |
| :--- | :--- | :--- |
| выключить thinking | `chat_template_kwargs: {"enable_thinking": false}` | да |
| уровень reasoning | `reasoning_effort` из словаря движка | `none\|low\|medium\|high\|max` |
| невалидное значение / число | — | `400` |

Потолок reasoning — 262144 (`--reasoning-budget-tokens`, ADR-0013): явный
бюджет запроса его переопределяет; при малом `max_tokens` движок сам урезает
thinking до остатка комнаты. Серверного потолка final-response в v0.8.0 нет —
потолок ответа задаёт клиент (`max_tokens`).

### Sampling

Серверный дефолт движка, клиентские поля его перекрывают: у basalt v0.8.0
дефолт — гайдовский thinking-набор Qwen4; non-thinking-набор
(0.7/0.80/20/0.0/1.5) задаётся на стороне клиента (например
`compat.extraBody` у omp). llama-swap правит тело запроса только
`stripParams: repetition_penalty` — basalt это поле игнорирует.

Особенности basalt: `logit_bias` → `400`; structured output вместе с tools
возвращает `200`; `reasoning_effort` числом → `400`. Oracle-проба шлюза
(2026-12-18): `top_k` и `top_p` проходят через bifrost до движка, `min_p`
шлюз стрипает; `temperature` и `presence_penalty` движок сверху не
ограничивает. Безопасное подмножество параметров — ADR-0006,
`docs/research/0013`.

## Холодный старт и состояния

Переключать нечего: модель одна и прелоадится на старте контейнера
(7–16 c; веса 6.8–9.9 c). После прогрева движок остаётся резидентным
(`globalTTL: 0`); `sendLoadingState: false` — in-stream баннера нет, прогресс
виден только в логах контейнера (ADR-0006). Конкурентные запросы обслуживают
два слота (`--max-running 2`); при отказе движка клиент получает ошибку
llama-swap, причина — в логе контейнера, ретраев нет по дизайну.

PowerOff в UI llama-swap посылает SIGTERM (graceful QUIT); следующий запрос
снова поднимает движок (прелоад после рестарта контейнера).

## Движок basalt v0.8.0 (Qwen4 NVFP4) — `qwen4-35b-a3b-basalt`

basalt v0.8.0 (форк Strata, тег `v0.8.0` = `bb70ebecd4`) — движок Qwen4 в
peer-режиме на двух картах: `--gpu 0,1 --gpu-mode peer --peer-reserve-mib
1024 --kv nvfp4 --max-context 1048576 --reasoning-budget-tokens 262144
--vision dynamic --max-running 2 --ple-io direct --ram-reserve-mib
10240`. Main — недисплейная GPU0, peer — дисплейная GPU1. Официальный
NVFP4-пак `.basalt` (34.4 ГБ, 20261215): DFlash 2 и динамический
vision-энкодер (sidecar `basalt-vision`); старый old-form пак 46.2 ГБ
сохранён на диске для отката. `--gpu-plan` на 1048576 даёт `fits` (все
10 240 экспертов в VRAM, два слота); запасной `--kv int8` — 677888 при двух
слотах (при 1048576 int8 не стартует).

Парковка сессий: RAM-ярус 28 GiB / 14 разговоров, порог свободной RAM
10 GiB, дисковый ярус 64 GiB в rw-маунте `/opt/models/cache` — сессии
переживают перезапуск движка без полного prefill. Каталог
`/opt/basalt/{bin,data,serve,tools,.venv}` — бинарник ищет install root над
собой. Приёмка 2026-12-18: два потока по 262 485 токенов — prefill
9.7/10.3 c, TTFT 10.4/20.1 c; 1M-промпт — needle на ~524k, prefill 52.3 c
(20.0k tok/s), decode 67.2 tok/s; min free GPU1 721–734 MiB, GPU0
635–657 MiB, `MemAvailable` ≥ 23.63 GiB, VmSwap 0 (`docs/benchmarks.md`,
ADR-0013).

## Бэкенды, выключенные из роутера

NInfer (`qwen3.8-27b`), Strata 0.2.28 (`qwen4-35b-a3b-strata`), llama.cpp
(пин b10438) и vLLM выключены из роутера и из образа (ADR-0009, ADR-0014):
движки, конфиги и ассеты удалены из репозитория, веса хоста сохранены как
история/точка отката. История — в git, ADR-0009/0011/0012/0014 и
`docs/research/0015`–`0019`.

## Диагностика и красные линии

Пошаговый ранбук операций, ресурсов и отката — `docs/runbook-qwen4.md`.
Быстрый путь:

```bash
docker logs --tail 200 llama-swap
nvidia-smi --query-gpu=index,memory.free --format=csv,noheader
free -m
```

- Красная линия VRAM: ≥ 512 MiB свободной VRAM на дисплейной GPU1 под пиковой
  нагрузкой. Приёмка basalt v0.8.0 (2026-12-18, peer, ctx 1M) держала минимум
  721 MiB на GPU1 и 635 MiB на GPU0; верификационный цикл автомата — минимум
  710 MiB. Запас над линией мал — следить за свободной VRAM при любом
  изменении профиля.
- RAM: постоянного свопа быть не должно; `MemAvailable` при 1M-прогоне —
  не ниже ~23.6 GiB.
- После ребута или обновления ядра — `scripts/nvidia-p2p/p2p-verify.sh`
  (пересборка модулей: `scripts/nvidia-p2p/rebuild-modules.sh`).

## Ручной smoke-набор

Проверка роутера и движка после смены конфига или версии — руками
(верификационные проходы — `docs/research/0014`, `0015`, приёмка basalt —
`docs/benchmarks.md`). Минимальный прогон:

```bash
# листинг: ровно один ID
curl -s http://localhost:8080/v1/models

# обычный ответ, reasoning, tools
curl -s http://localhost:8080/v1/chat/completions -H 'Content-Type: application/json' \
  -d '{"model":"qwen4-35b-a3b-basalt","messages":[{"role":"user","content":"Привет"}],"max_tokens":200}'
curl -s http://localhost:8080/v1/chat/completions -H 'Content-Type: application/json' \
  -d '{"model":"qwen4-35b-a3b-basalt","messages":[{"role":"user","content":"Привет"}],"reasoning_effort":"low","max_tokens":200}'

# путь bifrost: LAN-Host

curl -s http://127.0.0.1:8080/v1/chat/completions \
  -H 'Host: 192.168.17.99:8080' -H 'Content-Type: application/json' \
  -d '{"model":"qwen4-35b-a3b-basalt","messages":[{"role":"user","content":"Привет"}],"max_tokens":64}'
```

Каждая смена версии basalt — новая точка калибровки: сверять decode,
admission и VRAM-минимумы с приёмкой `docs/benchmarks.md`; длинные ответы
проверять с запасом `max_tokens`.

## Что не проверено (открытое)

- Качество ответов basalt на задачах программирования систематически не
  бенчмаркалось (приёмки — контрактные и нагрузочные).
- Патченный P2P-драйвер остаётся на хосте; нужен ли он basalt peer (в отличие
  от NInfer TP=2), отдельно не проверялось.
- Сетевая экспозиция: `8080` опубликован на всех интерфейсах без
  аутентификации (см. «Настройка»).
- Внешние конфиги клиентов (omp, opencode, bifrost, Hindsight) чистятся от
  удалённых ID отдельным шагом вне репозитория.

## Управление

```bash
# Роутер (llama-swap + basalt; сервис без compose-профилей)
docker compose up -d --wait --wait-timeout 1800
docker compose logs -f llama-swap
docker compose restart llama-swap       # после правок router/config*.yaml
docker compose up -d --force-recreate llama-swap   # после подмены router/config.yaml
docker compose build llama-swap         # после смены пинов/исходников в router/Dockerfile
docker compose down --remove-orphans
```

## Контакты

### Разработчик

- [Dmitrii Samoilenko](mailto:dimsamoylenko@gmail.com)