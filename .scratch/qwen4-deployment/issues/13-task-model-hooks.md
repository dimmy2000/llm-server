# Task: правила model-hooks для Qwen4 (если нужны)

Status: resolved
Type: task
Blocked by: 09, 11

## Question

(AFK) По матрице 09 и решению 11 привести шов `model-hooks` в соответствие
с Qwen4.

Требования:

- Если Qwen4-движки исполняют forced `tool_choice` и не страдают от
  F4-бюджета — **не добавлять** их в `models` (не трогать тело).
- Если нужны правила — расширить конфиг (по решению 11: per-model `models`
  и/или per-model effort-тиры), не ломая `qwen3.8-27b`.
- `go test ./...` в `router/model-hooks/`; `docker build` шва;
  `./accept.sh` на тестовом входе; обновить `hooks.json`, README, при
  необходимости `main_test.go`.
- Host/Origin-нормализация уже общая — проверить, что Qwen4 через `:8080`
  не получает 403.
- Не менять публичный контракт `qwen3.8-27b` и bifrost-путь.

Resolved when: изменения (или явное «не нужны») зафиксированы, тесты и
accept PASS, Answer содержит дифф/конфиг и результаты.

## Answer

Решение 2026-12-07: **изменения шва не нужны** (матрица 09, решение 11).

- F3 (forced `tool_choice` → `auto`) применяется только к `models:
  ["qwen3.8-27b"]`. Qwen4-движки исполняют `required`/именованный вызов
  сами — проверено через `:8080`: `qwen4-35b-a3b-basalt` с named
  `tool_choice` вернул `finish=tool_calls` и корректные аргументы, в логах
  шва **нет** ни одного `transform` для Qwen4-ID.
- F4 (даунгрейд effort по бюджету) для Qwen4 не нужен: словари effort
  клиентские (basalt `none|low|medium|high|max`, strata `off|low|high|xhigh`)
  и валидируются движками; llama.cpp в прод не идёт.
- Host/Origin-нормализация общая — Qwen4 через `:8080` отвечает 200 (не
  403).
- Публичный контракт `qwen3.8-27b` и bifrost-путь не тронуты.

**Проверки:** `go test ./...` локально не запускается — в окружении нет
`go`; шов не менялся, поэтому выполнены docker-проверки: `docker build`
шва (тот же исходник → новый digest слоя), `docker kill -s HUP`,
`./router/model-hooks/accept.sh` — **все проверки PASS** (stream, passthrough
3 моделей, счётчики tool_choice/effort); принудительный named tool_choice
для Qwen4 проходит без трансформа. `hooks.json` не менялся:
`models: ["qwen3.8-27b"]`.
