# Runbook: Qwen4-35B-A3B на basalt v0.8.0

[Назад](../README.md) · ADR-0013 · ADR-0014

Одна модель на `:8080` (llama-swap → basalt; шва `model-hooks` больше нет):

| ID | Движок | Контекст | Карты | Холодный старт |
| :--- | :--- | :--- | :--- | :--- |
| `qwen4-35b-a3b-basalt` | basalt v0.8.0 `bb70ebecd4` | 1048576 | 2 (peer: main GPU0 + peer GPU1) | ~7–16 c (веса 6.8–9.9 c); прелоад на старте |

## Обычные операции

```bash
docker compose up -d --wait --wait-timeout 1800
docker compose logs -f llama-swap
docker compose restart llama-swap      # после правок config.d/*
docker compose build llama-swap        # после смены пинов в router/Dockerfile
docker compose down --remove-orphans
```

Проверка: `curl -s http://localhost:8080/v1/models | jq -r '.data[].id'` —
ровно один ID. Правка `router/config.yaml` (одиночный маунт) требует
`up -d --force-recreate llama-swap`; `config.d/` — обычный `restart`.

## Проверка после изменений basalt

```bash
# контракт: ctx 1048576, text+image, tools
curl -s http://localhost:8080/v1/models | jq '.data[] | select(.id=="qwen4-35b-a3b-basalt")
  | {context_length, architecture, capabilities}'

# состояние движка: slots=2, kv=nvfp4, версия и коммит, бюджеты кэша
curl -s http://127.0.0.1:8080/upstream/qwen4-35b-a3b-basalt/metrics | jq .engine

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
Путь `/upstream/<id>/metrics` отдаёт llama-swap на публичном `:8080`
(в контейнере движок слушает свой порт на `127.0.0.1`).

## Артефакты Qwen4

- basalt (прод): `/opt/models/Qwen4-35B-A3B-Basalt-20261215/Qwen4-35B-A3B-NVFP4.basalt`
  (34 384 266 513 байт, официальный NVFP4, SHA-256
  `09bc931b1a7b8e2544fcc2b9d8c567f72e778fd4b4cbad0d7c21f7a74e3d07c0`);
  в контейнере — `/models/Qwen4-35B-A3B-Basalt-20261215/Qwen4-35B-A3B-NVFP4.basalt`.
  Проверка: `sha256sum -c` по этому пути на хосте.
- basalt (откат): `/opt/models/Qwen4-35B-A3B-Basalt/Qwen4-35B-A3B-NVFP4.basalt`
  (46.2 ГБ, old-form, прежний пак) — сохранён, текущим конфигом не
  используется. Совместимость с v0.8.0 не проверялась; прежний пин движка —
  в git-истории (ADR-0012).
- Веса выведенных NInfer/Strata остаются на диске (`/opt/models/Qwen3.8-*`,
  `/opt/models/Qwen4-35B-A3B-GGUF/`) как история/откат; стек их не читает.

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

## Типовые отказы

| Симптом | Причина / действие |
| :--- | :--- |
| `500 upstream command exited prematurely` | Движок упал на старте/в работе: смотреть `docker logs llama-swap` и `engine.log` basalt; освободить VRAM/RAM и повторить. |
| `request exceeds the context window` | prompt+max_tokens > 1048576; приёмка прошла на 1 048 496 prompt-токенов (+8 сгенерированных). Уменьшить промпт/max_tokens. |
| `--gpu-plan` даёт `no` / старт с `--kv nvfp4` не помещается | Запасной путь — `--kv int8` и `--max-context 677888` (2 слота, снимок 2026-12-18); в цепочке тикета — 524288. Правка `cmd` + `restart llama-swap`. |
| `MTP init: cudaMalloc … out of memory` | Уменьшить ctx/слоты или отключить MTP; проверить `--gpu-plan`. |
| `libcudart.so.13` not found | `LD_LIBRARY_PATH=/usr/local/cuda-13.3/lib64` в пер-модельном `env:` (уже задан). |
| `403 forbidden` на `:8080` | basalt отклоняет запросы с чужим `Origin` (браузерная страница) без API-ключа/`--allowed-host`; OpenAI-клиенты `Origin` не шлют. Проверить заголовок; при необходимости добавить `--allowed-host` в `cmd`. В репозиторном `cmd` стоит `--allowed-host dimmy-server` — имя привязано к этому хосту, при переезде на машину с другим hostname заменить. |
| Запрос к `qwen3.8-27b`/`qwen4-35b-a3b-strata` | ID удалены (ADR-0014): llama-swap отвечает ошибкой неизвестной модели; внешние конфиги чистятся отдельным шагом. |
| Порт `8080` занят при `up` | Старый контейнер `model-hooks` не снят: `docker rm -f model-hooks`, затем повторить `docker compose up -d --remove-orphans`. |

Логи: `docker logs llama-swap` (stdout движка); basalt:
`docker exec llama-swap sh -lc 'ls ~/.cache/basalt/*/engine.log'`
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
   `/models/Qwen4-35B-A3B-Basalt/Qwen4-35B-A3B-NVFP4.basalt`. Old-form пак
   требует движок с поддержкой старого формата; если v0.8.0 его не читает,
   вернуть прежний пин из git-истории (ADR-0012) и пересобрать образ.
3. **Полный откат уборки.** `git revert`/`git checkout` на состояние до
   ADR-0014, затем `docker compose up -d --remove-orphans`: старый образ
   `v265-capy0.16.11-qwen4` остаётся в локальном кэше Docker, образ
   `model-hooks:v1` — тоже; веса на диске не тронуты. Если кэш образа
   вычищен — `docker compose build llama-swap` из старого Dockerfile.
4. Проверить `/v1/models` (в откате — три прежних ID) и smoke.

Подробности замеров — `docs/benchmarks.md`, решения — ADR-0013/ADR-0014.