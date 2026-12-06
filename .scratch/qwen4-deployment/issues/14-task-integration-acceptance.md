# Task: приёмка интеграции в llama-swap + регресс qwen3.8-27b

Status: open
Type: task
Blocked by: 12, 13

## Question

(AFK) Поднять финальный стек и доказать, что Qwen4-модели работают через
llama-swap и публичный `:8080`, а `qwen3.8-27b` не сломан.

Проверить:

- `docker compose up -d --wait`: оба контейнера healthy; `/v1/models` на
  `:8081` и `:8080` содержит все заявленные ID, без 404-ловушек.
- Холодный старт и swap: запрос к каждому Qwen4-ID и обратно к
  `qwen3.8-27b`; порядок unload→start, отсутствие co-residency, время.
- Публичный вход `:8080`: streaming, tool calls, vision, reasoning,
  passthrough `GET /v1/models`; журнал `model-hooks` без неожиданных
  transform/upstream-ошибок.
- `qwen3.8-27b` smoke: ответ, tool call (forced через шов), reasoning,
  context; `strata-iq3`/`iq2` — если оставлены.
- Красные линии: GPU1 min free, RAM/своп, повторяемость после рестарта.
- Отказные сценарии: вытеснение, RAM-гейт/нехватка памяти, битый запрос;
  фиксация предсказуемого поведения.
- `./router/model-hooks/accept.sh` (или обновлённый эквивалент) — PASS.
- Путь отката: предыдущий образ + `git revert`/checkout конфигов; один
  пробный откат и возврат.

Resolved when: Answer содержит чек-лист PASS/FAIL, тайминги, красные линии,
результаты accept и отката; все FAIL объяснены.

## Answer
