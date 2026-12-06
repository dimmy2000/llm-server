# Task: opencode — модели и варианты reasoning для Qwen4

Status: open
Type: task
Blocked by: 11, 12

## Question

(AFK/HITL) Добавить финальные Qwen4-ID в opencode
(`~/.config/opencode/opencode.jsonc`) и проверить их в живом клиенте.

Требования:

- Для каждого ID из решения 11 — запись в `providers.llama-swap`
  (`http://localhost:8080/v1`) с правильным `reasoningField`/вариантами:
  basalt — `xhigh|high|low|off`; strata — `none|low|medium|high` (без
  `xhigh`, если неотличим); llama.cpp — по фактическому контракту 09.
- Не ломать существующие `qwen3.8-27b`, `strata-iq3`, `strata-iq2`,
  `providers.self-hosted`/`provider.openai`.
- Проверить: модель видна, запрос идёт через `:8080`, streaming, вариант
  `off`/instruct, tool calls; сохранить фрагмент конфига и результат.
- Конфиг вне репозитория — в Answer путь и дифф; в репозиторий — только
  документация (тикет 16).

Resolved when: opencode видит Qwen4-модели, варианты работают, Answer
содержит дифф конфига и проверки.

## Answer
