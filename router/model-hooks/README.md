# model-hooks — трансформ-шов перед llama-swap

Go-шов OpenAI-совместимого входа роутера: занимает публичный `:8080`,
перед `llama-swap` переписывает в запросном теле ровно два поля, всё остальное
пересылает байт в байт. Основание и отвергнутые альтернативы —
[ADR-0010](../../docs/adr/0010-model-hooks-shunt-before-llama-swap.md).

Закрывает две причины сбоя tool-calls у `qwen3.8-27b` (диагноз — ADR-0010;
живые записи — `repro/` рядом со скриптом, история — в git):

- **F3** — принуждение `tool_choice` (`required`, `any`, именованная функция)
  NInfer не исполняет: `400`
  «tool_choice for function 'bash' requires that exact function to be called,
  which NInfer cannot guarantee», запрос до модели не доходит.
- **F4** — `reasoning_effort` `max`/`xhigh`/`high` при малом completion-бюджете
  съедает весь бюджет thinking: `finish_reason=length`,
  `reasoning_tokens == бюджет`, пустой `content`, ни одного tool-call.

## Хуки

| Хук | Условие (всё сразу) | Действие |
|---|---|---|
| `tool_choice` | `model ∈ models` и `tool_choice` — принуждение: строка кроме `auto`/`none`; `{"type":"function", …}`; `{"type":"allowed_tools", "mode":"required"/"any"}` | значение заменяется на `tool_choice.forced_to` (по умолчанию `auto`) |
| `effort` | `model ∈ models`, `reasoning_effort ∈ downgrade_from` и бюджет (`max_completion_tokens`, иначе legacy `max_tokens`) > 0 и `< full_budget_min` | `reasoning_effort` понижается по тирам |

Бюджет не задан или не число — effort не трогается (не гадаем). `adaptive`,
`minimal`, `low`, `none`, `medium` не повышаются.

### Лестница effort (калибровка на живом capy-flash v0.16.11, 2026-12-04)

Запрос «Рассуждай максимально подробно о том, почему небо голубое…»,
`max_completion_tokens` = бюджет; в ячейках `reasoning_tokens / длина content`:

| бюджет | `xhigh` | `low` | `none` |
|---|---|---|---|
| 128 | 128 / 0 | 128 / 0 | 0 / 520 |
| 256 | 256 / 0 | 243 / 51 | 0 / 940 |
| 512 | 512 / 0 | 512 / 0 | 0 / 1907 |
| 1024 | 1024 / 0 | 262 / 2296 | 0 / 3330 |
| 2048 | 2048 / 0 | 202 / 5503 | 0 / 6577 |

На Qwen3.8 движок сводит `high`/`max`/`adaptive` к `xhigh`, а `minimal` — к
`low`, поэтому отдельные строки для них не нужны. `xhigh`/`high` съедают весь
бюджет до 2048; `low` на 512 ещё может оставить пустой `content`, с 1024 —
работает; `none` даёт `content` при любом бюджете. Отсюда тиры
(`budget < MaxBudget → Effort`, `full_budget_min = 16384`): `<1024 → none`,
`<4096 → low`, `<16384 → medium`, `≥16384` без изменений.

## Что шов не трогает

- GET-запросы и всё, что не `POST /v1/*` (`/v1/models`, `/api/*`, SSE
  `/api/events`, health llama-swap) — прозрачная пересылка;
- модели вне `models` (`strata-iq2`, `strata-iq3` и др.) — тело не разбирается
  как предмет изменения;
- тело с `Content-Encoding` (gzip и пр.) — пересылается как есть, случай
  пишется в журнал (`passthrough`, `reason=content_encoding`);
- неизвестные поля тела (`chat_template_kwargs`, `metadata`, …) и HTML в
  контенте — сохраняются сырыми байтами, `SetEscapeHTML(false)`;
- ответ движка: не меняется; статус `≥ 400` только логируется.

## Host/Origin к движку

NInfer 0.16.11+ включает local-only guard: при `--host 127.0.0.1` (наш случай)
любой запрос с не-loopback `Host` или `Origin` получает `403 forbidden`
(«refused a cross-origin or non-local request; bind a non-loopback address or
pass --cors to allow browser clients»). Публичный вход — шов на `0.0.0.0:8080`,
поэтому клиенты приходят с LAN-адресом или именем bifrost-шлюза, а не с
`127.0.0.1`. Шов нормализует `Host` и (если он присутствует) `Origin` до
`127.0.0.1` / `http://127.0.0.1`; реальный адрес клиента остаётся в
`X-Forwarded-For`. Защита движка при этом не отключается — `--cors` не нужен,
прямые не-loopback запросы к NInfer по-прежнему получают `403`.

## Конфиг

`hooks.json` (маунтуется в контейнер на `/etc/modelhooks/config.json`; путь
меняется флагом `-config` или `HOOKS_CONFIG`). Правка + `docker kill -s HUP
model-hooks` — без пересборки и без рестарта контейнера; неудачная правка не
роняет шов (новый конфиг не принят, старый работает, в журнале `reload_failed`).

| Ключ | Дефолт | Смысл |
|---|---|---|
| `listen` | `:8080` | адрес шва |
| `upstream` | обязателен | адрес роутера (`http://llama-swap:8080` в docker-сети) |
| `models` | обязателен, непуст | защищаемые запрошенные ID; алиасы llama-swap перечисляются здесь явно |
| `max_body_bytes` | `41943040` (40 MiB) | потолок тела, как `httpMaxBodySize` у llama-swap; выше — `413` |
| `dry_run` | `false` | `true`: решения считаются и пишутся в журнал, тело не меняется (режим тени) |
| `log_all` | `false` | `true`: писать и запросы без изменений (для разбора, кто именно просил принуждение) |
| `tool_choice.enabled` | `true` | выключить хук F3 |
| `tool_choice.forced_to` | `auto` | на что менять принуждение (`auto` или `none`) |
| `effort.enabled` | `true` | выключить хук F4 |
| `effort.full_budget_min` | `16384` | бюджет, ниже которого effort понижается |
| `effort.downgrade_from` | `max, xhigh, high` | какие значения понижать |
| `effort.tiers` | `1024→none, 4096→low, 16384→medium` | лестница; последний тиры обязан равняться `full_budget_min` |

Конфиг с неизвестным `effort`-значением (не из `none|minimal|low|medium|high|
xhigh|max|adaptive`) или неубывающими тирами — ошибка запуска, а не 400 на
запросах.

## Журнал и статистика

`stdout`, JSON-строки (одна на событие): `start`, `transform`, `passthrough`,
`upstream_status` (ответ роутера `≥ 400`, c телом-сниппетом), `upstream_error`,
`body_too_large`, `transform_error`, `reload`, `reload_failed`, `shutdown`.

```
{"budget":2048,"effort_from":"xhigh","effort_to":"low","event":"transform","model":"qwen3.8-27b","path":"/v1/chat/completions","ts":"2026-12-04T07:12:58.42Z"}
{"budget":64,"event":"transform","model":"qwen3.8-27b","path":"/v1/chat/completions","tool_choice_from":"{\"type\":\"function\",\"function\":{\"name\":\"bash\"}}","tool_choice_to":"auto","ts":"2026-12-04T07:13:03.16Z"}
```

`GET /modelhooks/stats`: `requests`, `transforms`, `tool_choice_rewrites`,
`effort_rewrites`, `transform_errors`, `upstream_errors`, `passthrough_encoded`,
`body_too_large`. `GET /healthz`: версия, upstream, модели, `dry_run`, время
пуска конфига.

Регрессия ищется по журналу: `docker logs model-hooks | grep '"event":"transform"'`.

## Установка

```bash
cd "llm-server/router/model-hooks"
# 1. тесты и образ (go-модуль без внешних зависимостей; сеть не нужна)
docker run --rm -v "$PWD":/src -w /src golang:1.25-alpine go test ./...
docker build -t llm-server/model-hooks:v1 --build-arg VERSION=v1 .
# 2. поднимать — из корня llm-server: корневой docker-compose.yaml включает
#    router/docker-compose.yaml (проект `llm-server`, сеть llm-server_default).
#    Сервис уже внесён в compose коммитом; compose.patch — для чистой копии
#    до применения (на применённом чекауте `git apply` откажет).
cd "llm-server" && docker compose up -d
```

Если `golang:1.25-alpine` не тянется с Docker Hub (CDN нестабилен):
`docker pull mirror.gcr.io/library/golang:1.25-alpine && docker tag
mirror.gcr.io/library/golang:1.25-alpine golang:1.25-alpine`
(digest `sha256:1ae0735f00daffa3aaf1363a5184c0d2dc55c78e3db4ec70241cdac97bf84b59`).

После подъёма: `curl -s localhost:8080/healthz` (шов), `curl -s
localhost:8081/v1/models` (роутер напрямую, слушает `127.0.0.1:8081`), `docker ps`
— оба healthy. Роутер больше не слушает `:8080`: иначе клиент, знающий адрес
хоста, обходит шов.

## Приёмка (теневой прогон на `:18080` и живой вход `:8080` — оба 2026-12-04)

Скрипт `accept.sh` (этот каталог) прогоняет все кейсы через указанный вход и
печатает вердикт по каждому: выход `0` — принято, `1` — есть FAIL, `2` — на входе
нет шва (значит применение ещё не сделано).

```bash
./accept.sh                            # после применения: вход шва :8080
./accept.sh http://127.0.0.1:18080     # тень: шов на :18080 перед живым роутером
# аргументы: [ENDPOINT] [DIR_REPRO] [CONTAINER]
```

Каталог repro-тел по умолчанию — `repro/` рядом со скриптом (записанные
`req_E*.json` / `raw_E*.json` живых прогонов 2026-12-04; исходные записи
efforts удалены из `.scratch`, полная история — в git).

Результат прогона 2026-12-04 (шов на `:18080`, живой `llama-swap` как upstream) —
все кейсы PASS:

| Кейс | Без шва (записано в `live-repro/`) | Через шов |
|---|---|---|
| `req_E4` — `tool_choice` именованная `bash` | `400` «…NInfer cannot guarantee» | `200`, finish=length |
| `tool_choice="required"` + `calculator` | `400` «requires at least one tool call…» | `200`, finish=tool_calls, `calculator(a=2,b=2)` |
| `req_E5` — `xhigh` @128 | reasoning 128/128, content пуст | `xhigh→none`: reasoning 0, content 538 |
| `xhigh` @2048 (калибровочный промпт) | reasoning 2048, content пуст | `xhigh→low`: reasoning 347, content 5345 |
| `stream: true` | — | `200`, 17 SSE-фреймов, без буферизации |
| `GET /v1/models`, счётчики хуков | — | `200` (3 модели); tool_choice=2, effort=2 |

Живой прогон после применения (шов на прод-входе `:8080`, `./accept.sh` без
аргументов, 2026-12-04 10:36) — те же проверки PASS: `200` со структурным
`calculator`-вызовом на `tool_choice="required"`, reasoning 0 @128 и 197 @2048,
18 SSE-фреймов. Путь через bifrost подтверждён по `bifrost.logs`: за час до
подъёма — 8 запросов `qwen3.8-27b` с ошибкой `cannot guarantee`, после подъёма
(10:36–10:45) — 3 запроса, все `success`, 0 принуждающих `400`; за то же окно
шов переписал `tool_choice` 4 раза и `effort` 3 раза при `transform_errors` 0
(`GET :8080/modelhooks/stats`).

Записи живых прогонов целиком (в том числе `req_E3_full` @2048 — реальный
omp-промпт с 15 инструментами: reasoning 776→240, completion 877→305, те же
tool-calls) — в [ADR-0010](../../docs/adr/0010-model-hooks-shunt-before-llama-swap.md).

## Эксплуатация

- **Тень перед включением**: `dry_run: true` + `log_all: true`, `kill -s HUP`,
  день работы — по журналу видно, какие клиенты и с какими телами просят
  принуждение или `max` при малом бюджете; потом `dry_run: false`.
- **Перемер калибровки** (обязателен при смене версии NInfer — правило AGENTS
  про версии движков): сетка `128/256/512/1024/2048 × xhigh/high/low/minimal/none`
  **напрямую в роутер** (`127.0.0.1:8081`, в обход шва: через `:8080` шов сам
  понизит effort). Затем правка `effort.tiers` в `hooks.json` + `HUP`. Прогон:
  ```bash
  for b in 128 256 512 1024 2048; do for e in xhigh low minimal none; do
    curl -sS -X POST http://127.0.0.1:8081/v1/chat/completions -H 'Content-Type: application/json' \
      -d "{\"model\":\"qwen3.8-27b\",\"messages\":[{\"role\":\"user\",\"content\":\"Рассуждай максимально подробно о том, почему небо голубое\"}],\"reasoning_effort\":\"$e\",\"max_completion_tokens\":$b}" \
      | jq -c '{b:'"$b"',"e":"'"$e"'",rt:.usage.completion_tokens_details.reasoning_tokens,content_len:((.choices[0].message.content//"")|length)}'
  done; done
  ```
- **Откат**: реверс коммита сервиса (тот же дифф — `compose.patch`,
  `git apply -R router/model-hooks/compose.patch` к дореверсному состоянию) +
  `docker compose up -d` — `llama-swap` возвращает `8080:8080`, шов выключен;
  образ и каталог остаются.

## Ежедневная проверка (systemd-таймер)

`modelhooks-check.sh` + юниты `modelhooks-check.{service,timer}` рядом со
скриптом: ежедневная проверка шва на живом прод-входе и на пути через bifrost.
Установка (уже выполнена 12-04):

```bash
cd "llm-server/router/model-hooks"
sudo cp modelhooks-check.service modelhooks-check.timer /etc/systemd/system/
sudo systemctl daemon-reload && sudo systemctl enable --now modelhooks-check.timer
```

`User=dimmy` обязателен: проверка ходит по пользовательскому ssh-алиасу `nas` и
в docker. Расписание — 09:30 Europe/Moscow, `Persistent=true` (догоняющий запуск
после простоя), окно `CHECK_WINDOW_HOURS` = 24 ч, но начало окна никогда не
раньше подъёма шва `APPLY_UTC = 2026-12-04 07:36:50`.

Что проверяется за окно:

- **шов живой**: `/healthz` → `status=ok` и `upstream` = роутер; дельты
  lifetime-счётчиков `/modelhooks/stats` относительно прошлого прогона
  (`modelhooks-check.state`): `transform_errors>0` → FAIL, lifetime
  `requests=0` → FAIL, ноль запросов за окно → предупреждение (шов простаивал);
- **журнал контейнера** за окно: число `transform`-решений (0 → предупреждение)
  и `upstream_error` (предупреждение);
- **путь через bifrost** (`ssh nas`, `docker exec clickhouse clickhouse-client`,
  строки `bifrost.logs` с `provider='llama', model='qwen3.8-27b`):
  `cannot guarantee` / `requires at least one tool call` — принуждающие `400`,
  их не должно быть ни одной (**FAIL**); `<tool_call` или `<invoke name=` в
  ответе — текстовая tool-call разметка, и `finish_reason":"length"` — обе
  сравниваются с суточной базой «до шва» (порог — 2× базы, но не ниже 5 строк);
  структурные `retain`-вызовы — предупреждение, если их ноль.

Выход: `0` = PASS/WARN, `1` = FAIL или CHECK_ERROR (ssh, docker или CH
недоступны — это не «проблема шва», и в журнале systemd она выглядит красной).

Куда смотреть:

| Файл | Смысл |
|---|---|
| `journalctl -u modelhooks-check.service` | последние строки прогона и вердикт |
| `~/monitoring/modelhooks-check.tsv` | история: строка на прогон, `reason` — текст проблем |
| `~/monitoring/modelhooks-check.base.tsv` | база «до шва», пишется один раз: 9 439 строк за 14 суток, 886 принуждающих `400` (63/сутки), 107 строк с текстовой разметкой (7.6/сутки), 39 `length` (2.8/сутки), 0 структурных `retain` |
| `~/monitoring/modelhooks-check.state` | счётчики шва прошлого прогона (для дельт) |
| `~/monitoring/modelhooks-check.marker` | есть только при FAIL/WARN; снимается при PASS, причина остаётся в TSV |

Переопределения: `SHUNT_ENDPOINT`, `CHECK_WINDOW_HOURS`, `MODELSHOOKS_LOG_DIR`,
`NAS_SSH`, `CH_CONTAINER`, `SHUNT_CONTAINER`. Пуш-канал для таких проверок в
инфраструктуре не заведён. Первые сутки окно неполное (отсечка по `APPLY_UTC`),
суточные пороги по-настоящему работают с 2026-12-05.

## Ограничения

- Шов читает запросное тело целиком (40 MiB) и пишет `Content-Length` заново;
  стрим **ответа** не буферизуется (`FlushInterval = -1`), но стрим **запроса**
  не поддерживается.
- `models` — точные ID, как их запрошил клиент. Для `qwen3.8-27b` алиасов нет:
  в `config.d/` только `qwen3.8-27b`, `strata-iq3`, `strata-iq2`, и bifrost
  пересылает имя без переписывания (`bifrost.logs` за 7 суток: 5 800 строк
  `provider='llama', model='qwen3.8-27b'`, `served_model` пуст) — значит
  `["qwen3.8-27b"]` покрывает оба пути к модели (bifrost и прямой llama.cpp).
  Новый алиас роутера надо добавить в `models`, иначе шов его не защитит.
- Ответ движка не меняется: если клиент просит принуждение и модель решила не
  звать инструмент, это видно только в журнале `transform` + ответе модели.
- Шов — единственная точка на входе: при его падении `:8080` недоступен
  (healthcheck + `restart: unless-stopped`; откат — один реверс патча).
