# ADR-0010: Трансформ-шов `model-hooks` перед llama-swap (tool-calls qwen3.8-27b)

Status: принято 2026-12-04 (владелец); superseded by ADR-0014 (2026-12-19) —
шов удалён, llama-swap снова занимает публичный `:8080`. Реализация,
офлайн-проверка и применение к живому роутеру — 2026-12-04 (прод-вход
`:8080`, приёмка `accept.sh` PASS 7/7; путь через bifrost — 0 принуждающих
`400` после подъёма).

Историческая запись: ссылки ниже на `router/model-hooks/*` и `repro/`
указывают на файлы, удалённые из рабочего дерева ADR-0014; их содержимое
остаётся в git-истории (коммит `04bb30b`), диагноз F3/F4 —
`docs/research/0020-bifrost-toolcall-transparency.md`.

## Контекст

С ~2026-11-01 вызовы инструментов между omp и `qwen3.8-27b` не исполняются:
модель печатает tool-call текстом в ответе, принуждающий `tool_choice` даёт
`400` от движка, а запросы с малым completion-бюджетом тратят весь бюджет на
thinking и возвращают пустой `content`. Полный разбор —
`docs/research/0020-bifrost-toolcall-transparency.md`; живые записи запросов
(`req_E*.json`) и ответов (`raw_E*.json`) — `router/model-hooks/repro/`
(удалён ADR-0014; содержимое — в git-истории, коммит `04bb30b`). Из плана
исправления для этого
репозитория остаются два требования:

- **F3**: принуждение `tool_choice` (`required`, `any`, именованная функция)
  NInfer не исполняет и отвечает `400` — запрос до модели не доходит;
- **F4**: `reasoning_effort` `max`/`xhigh`/`high` при completion-бюджете
  меньше порога съедают весь бюджет thinking (`reasoning_tokens == бюджет`,
  `finish_reason=length`, пустой `content`, ни одного tool-call).

Где это можно разместить — два проверенных факта:

1. **bifrost v2.7.0 на nas — статический musl-бинарник** (`docker inspect`:
   base `scratch`, `CGO_ENABLED=0`): Go-плагины (`.so`) в него не загрузить,
   динамические плагины bifrost (`plugin-Luna*`) требуют сборки внутри дерева
   исходников bifrost. Значит «хук в bifrost» = форк бинарника production-
   сервиса со своим циклом обновлений. Отклонено.
2. **Декларативные рычаги есть, но безусловны**: у bifrost — datasheet-override
   `reasoning_effort` по модели (`config.db`, provider `llama`, id 1); у
   llama-swap v265 — `filters.setParams` / `setParamsByID` / `stripParams`
   (`internal/config/filters.go`, защищены только `model`). Ни тот, ни другой
   не выражают условие «по бюджету ответа», то есть F4 declaratively не
   закрывается вовсе; F3 закрыться может, но тогда F4 всё равно требует места,
   где тело разбирается.

Отдельно: к роутеру ходят не только через bifrost — прямой клиент
(`opencode`, интернет-туннель `dimmy-infra-tunnel-vm`, отладка `curl`). Шов,
стоящий перед роутером, закрывает все эти пути одним механизмом; шов внутри
bifrost закрыл бы только bifrost-путь.

## Решение

### 1. Новый сервис `model-hooks` занимает публичный вход роутера

`router/model-hooks/` — Go-шов (только stdlib, без внешних зависимостей):

```
bifrost (nas) ─┐
opencode      ─┤                       http://llama-swap:8080
туннель       ─┼─► model-hooks :8080 ──► llama-swap (контейнер, без публикации)
отладка       ─┘        трансформ POST /v1/*      отладка/UI: 127.0.0.1:8081
```

- `router/docker-compose.yaml` — порт `8080:8080` у `llama-swap` меняется на
  `127.0.0.1:8081:8080`, добавляется сервис `model-hooks` с `8080:8080`.
  Готовый патч: `router/model-hooks/compose.patch` (проверен
  `git apply --check`).
- Образ `llm-server/model-hooks:v1`: build-стадия `golang:1.25-alpine`,
  `CGO_ENABLED=0`, финальная стадия `scratch`, 9.3 МБ
  (`sha256:78549f60a234f27be1acef4cd299ad4a50975791682cdd1fe09070979d73bc0d`).
- Конфиг — маунтом на `/etc/modelhooks/config.json` (правка + `docker kill -s
  HUP model-hooks` без пересборки и без рестарта контейнера).
- `bifrost` не тронут: `base_url` провайдера `llama` остаётся
  `http://192.168.17.99:8080` (живая проверка `config.db`).

### 2. Два хука, остальное — прозрачная пересылка

| Хук | Условие | Действие |
|---|---|---|
| `tool_choice` | `model ∈ models` и `tool_choice` = принуждение: строка кроме `auto`/`none`, `{"type":"function",…}`, `{"type":"allowed_tools","mode":"required"/"any"}` | значение → `auto` (`forced_to` в конфиге) |
| `effort` | `model ∈ models`, `reasoning_effort ∈ {max, xhigh, high}` и completion-бюджет (`max_completion_tokens`, иначе `max_tokens`) известен и `< full_budget_min` | понижение по тирам (ниже) |
| прочее | GET, не-`/v1/`-пути, `/v1/models`, embeddings, другие модели, сжатое тело, неизвестные поля тела, ответ движка | байт в байт через `httputil.ReverseProxy` (`FlushInterval = -1`) |

Лестница тиров откалибрована на живом движке (таблица в
`model-hooks/README.md`); перемерена на capy-flash v0.16.11 (2026-12-04,
ADR-0011): `<1024 → none`, `<4096 → low`, `<16384 → medium`,
`≥ 16384` — не трогать (`full_budget_min = 16384` — порог из плана). У самого
низа thinking не понижается, а выключается: на v0.16.11 `low` на 512 ещё
может оставить пустой `content`, с 1024 — работает (на v0.4.6 — с 512).

Ошибки трансформации не роняют запрос: неразобранное тело пересылается
исходным, случай пишется в журнал (`transform_error`). Журнал — JSON-строки
(`transform`, `passthrough`, `upstream_status`, `upstream_error`,
`body_too_large`, `transform_error`, `reload`), служебные `GET /healthz` и
`GET /modelhooks/stats` (счётчики переписываний) на роутер не уходят.

### 3. Верификация (2026-12-04, живое железо)

Статика: `go vet ./...` чисто, `go test ./...` — все кейсы зелёные (в том
числе написания принуждения `tool_choice` (включая `allowed_tools`), предпочтения ключа бюджета,
сохранение неизвестных полей и HTML-контента без экранирования, стрим
без буферизации, 413 на переразмерном теле). Патч конфига: `git apply --check`
OK. Сборка образа: OK.

Живой A/B (шов контейнером на `:18080`, upstream — живой `llama-swap :8080`;
записанные тела из `router/model-hooks/repro/`, перенесены из efforts):

| Запрос | Напрямую на роутер | Через шов |
|---|---|---|
| `req_E4`: `tool_choice = {"type":"function","function":{"name":"bash"}}` | `400` «tool_choice for function 'bash' requires that exact function to be called, which NInfer cannot guarantee» | `200`, `finish_reason=stop` |
| `tool_choice = "required"` + инструмент `calculator` | `400` «tool_choice='required' requires at least one tool call, which NInfer cannot guarantee» | `200`, `finish_reason=tool_calls`, вызов `calculator(a=2,b=2)` |
| `req_E5`: `xhigh` @ 128 токенов | `finish=length`, `reasoning_tokens=128/128`, `content` пустой | `xhigh→none`: `reasoning_tokens=0`, `content` 512 символа |
| `req_E3_full`: `xhigh` @ 2048 (реальный omp-промпт, 15 инструментов) | `reasoning 776 / completion 877`, `finish=tool_calls` | `xhigh→low`: `reasoning 240 / completion 305`, `finish=tool_calls` |
| `stream: true` | ttfb 0.96 мс, 21 485 байт, 1.76 с | ttfb 1.14 мс, 7 558 байт, 0.61 с |

Полная сетка калибровки лестницы и журнал шва — `model-hooks/README.md`
(значения в таблице §3 — от проверки дня принятия, на v0.4.6; после
перемера на v0.16.11 актуальные — там же).

## Отвергнутые альтернативы

- **Хук в bifrost (плагин или форк бинарника)**: образ статический, Go-плагины
  не загружаются; собственный форк bifrost = отдельный цикл поддержки
  production-лога. Кроме того закрылся бы только bifrost-путь к роутеру.
- **Только декларативно** (bifrost datasheet-override `reasoning_effort` +
  `filters.setParams`/`stripParams` llama-swap): F4 не выражается вовсе —
  рычаг не видит бюджет запроса; F3 выразимо, но держать два механизма вместо
  одного Means два места, где нужно помнить про защиту.
- **Шов на nas, между bifrost и роутером**: сервис вне репозитория роутера,
  не покрывает прямых клиентов роутера; два сетевых хопа вместо одного.
- **Правка только клиента (omp)**: не чинит `opencode`/туннель и не снимает
  `400` для других клиентов; F4 — свойство движка, а не клиента.
- **Поднимать бюджет вместо понижения effort**: F4-запросы (aux-вызовы
  `retain`, заголовки сессий) малы по замыслу; раздувать их — платить
  задержкой за каждый.

## Последствия

- Публичный вход роутера — через шов. `llama-swap` доступен локально на
  `127.0.0.1:8081` (UI llama-swap, `docker logs llama-swap`, SSE
  `/api/events` — без изменений; меняется только адрес локальной отладки).
- Шов — единая точка на пути к модели: его падение снимает и защиту, и вход
  (`restart: unless-stopped` + healthcheck; откат — один реверс патча, порт
  возвращается роутеру). Декларативные рычаги (datasheet-override у bifrost,
  `filters.setParams` у llama-swap) остаются необязательным вторым слоем —
  они не выразили бы F4 и не описаны как обязательные.
- Новые границы: шов читает запросное тело целиком (потолок
  `max_body_bytes` = 40 MiB, как `httpMaxBodySize` у llama-swap), тело с
  `Content-Encoding` пересылается без трансформации (случай виден в журнале),
  `models` — точные запрошенные ID (алиасы llama-swap надо перечислять в
  `models` явно, иначе шов их не увидит).
- Лестница `effort` — первоначально калибровка поведения NInfer v0.4.6 при
  малых бюджетах; по правилу AGENTS про версии движков она обязана быть
  перемерена при смене NInfer (команды перемера — в `model-hooks/README.md`).
  Перемерена на capy-flash v0.16.11 (2026-12-04, ADR-0011; текущие тира —
  в `hooks.json` и §2 выше).
- `router/model-hooks/` — новый код репозитория; он, применение к живому compose
  (сервис шва + порт роутера `127.0.0.1:8081`) и этот ADR — коммиты 2026-12-04.
- Клиенты (omp, opencode, туннель, bifrost-маршруты `ninfer-qwen3-8`) не
  меняются: контракт трёх ID ADR-0007/0009 и публичный порт сохранены.

## Дополнение 2026-12-04: loopback-guard NInfer 0.16.11

NInfer 0.16.11+ при `--host 127.0.0.1` включает local-only guard: запрос с
не-loopback `Host` или `Origin` получает `403 forbidden` («refused a
cross-origin or non-local request…»; `src/serve/http_server.cpp`, флаг
`--cors` или не-loopback bind снимают защиту). Шов — публичный вход на
`0.0.0.0:8080`, а bifrost ходит на `http://192.168.17.99:8080`; llama-swap и
сам NInfer сохраняют клиентский `Host`, поэтому после апгрейда движка путь
bifrost/LAN стал отдавать `403`. Шов теперь выставляет к роутеру
`Host: 127.0.0.1` и, если `Origin` присутствует, `Origin:
http://127.0.0.1`; реальный клиент остаётся в `X-Forwarded-For`. Защита
движка не отключается (`--cors` не добавлен): прямой не-loopback запрос к
`127.0.0.1:8081` по-прежнему получает `403`, а публичный вход снова доступен
c LAN и из bifrost (проверено: `200` на оба пути).

Опора: `docs/research/0020-bifrost-toolcall-transparency.md`;
живые записи запросов — `router/model-hooks/repro/` (`req_E1/E3_full/E4/E5.json`
и `raw_E*.json`, перенесены из efforts); пробники effort — в git-истории
(probe_effort_2048.json, probe_effort_rambler_2048.json);
источники bifrost v2.7.0 (`/tmp/bifrost-src-270`, `docs/guides/plugin-development.md`)
и `docker inspect` живого bifrost-образа; `llama-swap/internal/config/filters.go`;
живой `config.db` bifrost (provider `llama` → `http://192.168.17.99:8080`);
вывод `go vet`/`go test`, `docker build`, `git apply --check`, журнал шва
2026-12-04.
