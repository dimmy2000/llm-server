# Task: правила model-hooks для Qwen4 (если нужны)

Status: open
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
