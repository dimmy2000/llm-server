# Runbook: Qwen4-35B-A3B (basalt v0.8.0 / Strata 0.2.28)

[Назад](../README.md) · ADR-0012 · ADR-0013

Три модели на `:8080` (шов `model-hooks` → llama-swap `:8081`):

| ID | Движок | Контекст | Карты | Холодный старт |
| :--- | :--- | :--- | :--- | :--- |
| `qwen3.8-27b` | NInfer TP=2 v0.16.11 | 196608 | 2 (P2P) | ~7–9 c |
| `qwen4-35b-a3b-basalt` | basalt v0.8.0 `bb70ebecd4` | 1048576 | 2 (peer: main GPU0 + peer GPU1) | ~7–16 c |
| `qwen4-35b-a3b-strata` | Strata 0.2.28 GGUF Q6 | 262144 | 2 (layer split) | ~18–29 c |

## Обычные операции

```bash
docker compose up -d --wait --wait-timeout 1800
docker compose logs -f llama-swap
docker compose restart llama-swap      # после правок config.d/*, router/strata/*
docker compose build llama-swap        # после смены пинов в router/Dockerfile
docker compose down --remove-orphans
```

Проверка: `curl -s http://localhost:8080/v1/models | jq -r '.data[].id'` — три ID.
Правка `router/config.yaml` (одиночный маунт) требует
`up -d --force-recreate llama-swap`; `config.d/` и `router/strata/` — обычный
`restart`.

## Проверка после изменений basalt

```bash
# контракт: ctx 1048576, text+image, tools, vision
curl -s http://localhost:8080/v1/models | jq '.data[] | select(.id=="qwen4-35b-a3b-basalt")
  | {context_length, architecture, capabilities}'

# состояние движка: slots=2, kv=nvfp4, версия и коммит, бюджеты кэша
curl -s http://127.0.0.1:8081/upstream/qwen4-35b-a3b-basalt/metrics | jq .engine

# smoke через публичный вход (текст; tools/structured/image — как в приёмке)
curl -s http://localhost:8080/v1/chat/completions -H 'Content-Type: application/json' \
  -d '{"model":"qwen4-35b-a3b-basalt","messages":[{"role":"user","content":"Привет"}],"reasoning_effort":"none","max_tokens":64}'

# стартовые строки
docker logs llama-swap | grep -E '\[server\] qwen4-35b-a3b-basalt|slots +2 '

# потолок reasoning: запрос с малым max_tokens пишет в лог
# '[server] thinking budget N tokens, output cap M (answer-room auto)'
```

В `/metrics` у движка ожидаются `"version":"0.8.0"`, `"commit":"bb70ebecd4"`,
`"kv":"nvfp4"`, `"max_context":1048576`, `"batch_slots":2`,
`"conversation_cache_mib":28672`, `"conversation_cache_slots":14`.
Порт upstream выдаёт llama-swap; путь `/upstream/<id>/metrics` работает через
UI-порт `127.0.0.1:8081` (в контейнере движок слушает `127.0.0.1:5801`).

## Артефакты Qwen4

- basalt (прод): `/opt/models/Qwen4-35B-A3B-Basalt-20261215/Qwen4-35B-A3B-NVFP4.basalt`
  (34 384 266 513 байт, официальный NVFP4, SHA-256
  `09bc931b1a7b8e2544fcc2b9d8c567f72e778fd4b4cbad0d7c21f7a74e3d07c0`);
  в контейнере — `/models/Qwen4-35B-A3B-Basalt-20261215/Qwen4-35B-A3B-NVFP4.basalt`.
  Проверка: `sha256sum -c` по этому пути на хосте.
- basalt (откат): `/opt/models/Qwen4-35B-A3B-Basalt/Qwen4-35B-A3B-NVFP4.basalt`
  (46.2 ГБ, old-form, прежний пак) — сохранён, но текущим конфигом не
  используется; для возврата нужен и прежний пин движка (см. «Откат»).
- Strata Q6: `/opt/models/Qwen4-35B-A3B-GGUF/prepared/trunk40-q6.gguf`
  (28.3 ГБ) + `pack-q6/` (782 МБ) + `engram/Qwen4-35B-A3B-engram-Q8_0.gguf_file`
  (21.8 ГБ). Подготовка (идемпотентно):
  `scripts/qwen4/init-qwen4-models.sh`.
- RAM-гейт strata: `MemAvailable ≥ 20 ГиБ`, иначе мгновенный `500`-отказ
  upstream-команды с причиной в логах (fail fast, ретраев нет).

## Парковка сессий basalt

- `/opt/models/cache` — отдельный rw-маунт (при `ro` на `/opt/models`);
  дисковый ярус движка, файлы `<hex>-<hex>.bcs`.
- Бюджеты: RAM-ярус 28 GiB / 14 разговоров, порог свободной RAM 10 GiB,
  диск 64 GiB + 8 GiB очередь записи. Симптомы — в `engine.log`:
  `conversation cache: the outgoing conversation … went to RAM`,
  `read N tokens from disk … (GB of state)`, `restored … (live)`.
- Проверка каталога: `du -sh /opt/models/cache; ls /opt/models/cache | wc -l`.
  Файлы кэша не удалять при работающем движке — индекс в памяти; бюджет
  вытесняет старые разговоры сам. Кэш — не резервная копия.
- После `POST /api/models/unload/qwen4-35b-a3b-basalt` движок дописывает
  разговоры на диск (`conversation cache: N conversations written to disk at
  exit …; on disk …`) и восстанавливает их при следующем старте без полного
  prefill.

## Ресурсы

```bash
nvidia-smi --query-gpu=index,memory.free --format=csv,noheader
free -m
```

- Красная линия GPU1 (дисплейная) ≥ 512 MiB свободной VRAM. Приёмка
  2026-12-18 (peer, ctx 1M): min free GPU1 721–734 MiB, GPU0 635–657 MiB,
  `MemAvailable` ≥ 23.63 GiB, swap без роста, VmSwap движка 0.
- Запас GPU1 меньше, чем у однокарточного профиля: при изменении
  `--max-context`, `--max-running` или `--peer-reserve-mib` сначала снять
  `--gpu-plan`, потом переключать.
- `qwen3.8-27b` обязан продолжать работать после любых изменений.

## Типовые отказы

| Симптом | Причина / действие |
| :--- | :--- |
| `500 upstream command exited prematurely` на strata-ID | RAM-гейт: `strata: RAM gate: need 20GiB, MemAvailable …` в `docker logs llama-swap`. Освободить память/повторить; NInfer выгружается сам до старта Strata. |
| basalt: `request exceeds the context window` | prompt+max_tokens > 1048576; приёмка прошла на 1 048 496 prompt-токенов (+8 сгенерированных). Уменьшить промпт/max_tokens. |
| basalt не стартует с `--kv nvfp4` / `--gpu-plan` даёт `no` | Запасной путь — `--kv int8` и `--max-context 677888` (2 слота, снимок 2026-12-18); в цепочке тикета — 524288. Правка `cmd` + `restart llama-swap`. |
| `MTP init: cudaMalloc … out of memory` | Запуск `.strata`-пака с `--mtp` при 256K (не наш прод-путь). Убрать MTP или уменьшить ctx. |
| basalt/strata: `libcudart.so.13` not found | `LD_LIBRARY_PATH=/usr/local/cuda-13.3/lib64` в пер-модельном `env:` (уже задан). |
| Qwen4 через `:8080` даёт 403 | Host/Origin-нормализация шва; проверить, что запрос идёт через `:8080`, а не напрямую в `:8081`. |
| Strata vision 400 «started without the vision encoder» | `--vision` + `strata-vision` не включены в прод-конфиге (текст работает). |
| Запрос к другому ID ждёт сотни секунд | FIFO v265 обслуживает резидентную модель, пока по ней идёт трафик; разгрузить вручную `POST :8081/api/models/unload/<id>` (in-flight получат 502, как при штатном unload) или дождаться паузы. |
| `qwen3.8-27b` просит `403`/не отвечает | Шов и NInfer-слой не менялись; см. `docs/runbook-strata.md`/README model-hooks. |

Логи: `docker logs llama-swap` (stdout движков), файл-лог Strata —
`docker exec llama-swap cat /opt/strata/strata-qwen4-strata.log`.
basalt: `docker exec llama-swap sh -lc 'ls ~/.cache/basalt/*/engine.log'`
(в контейнере HOME=/root), читать `…/engine.log`.

## Откат

Все шаги — обычные операции Docker, без ручных lifecycle-скриптов.

1. **`nvfp4` → `int8` (движок и пак прежние).** В
   `router/config.d/40-qwen4-basalt.yaml` заменить `--kv nvfp4` на
   `--kv int8` и `--max-context 1048576` на `--max-context 677888` (или
   524288 по цепочке тикета). `docker compose restart llama-swap`, затем
   повторить проверку из «Проверка после изменений basalt» (`kv=int8`,
   `batch_slots=2`) и smoke.
2. **Пак → старый.** Вернуть в `cmd` путь
   `/models/Qwen4-35B-A3B-Basalt/Qwen4-35B-A3B-NVFP4.basalt`; старый пак
   old-form требует движок с пином main ≥ `97c1041` — без возврата пина
   (шаг 3) не заработает.
3. **Движок → прежний пин.** В `router/Dockerfile` вернуть
   `BASALT_GIT_REF=a942f4483074` и прежнюю установку зависимостей
   (`requirements.txt`); `docker compose build llama-swap`, затем
   `docker compose up -d --wait --wait-timeout 1800` (или
   `up -d --force-recreate llama-swap`).
4. Проверить `/v1/models` — три прежних ID, затем smoke `qwen3.8-27b` и
   `qwen4-35b-a3b-basalt`.

Полный возврат к топологии ADR-0012 (одна карта, ctx 262144, old-form пак)
— это шаги 2 и 3 плюс `--gpu 0 --kv int8 --max-context 262144 --max-running 1`
и снятие флагов парковки/peer и `--reasoning-budget-tokens`.

Подробности замеров — `docs/benchmarks.md`, решения — ADR-0013 (и ADR-0012
для Strata/ID).