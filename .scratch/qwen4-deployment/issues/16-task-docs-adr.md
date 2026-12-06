# Task: документация, ADR и runbook Qwen4

Status: open
Type: task
Blocked by: 12, 14

## Question

(AFK) Обновить документацию репозитория под новую топологию и Qwen4.

Требования:

- `docs/adr/`: новый ADR (номер следующий) — топология Qwen4 (движки в
  образе/контейнерах, ID с префиксами, обе карты vs single-card, версии,
  RAM/VRAM), с supersede/дополнениями к ADR-0008/0009/0010, если нужно.
- `docs/runbook-qwen4.md`: запуск/останов, RAM-гейты, холодные старты,
  типовые отказы, логи, красные линии, откат; ссылки на research 01–03.
- `AGENTS.md`: архитектура, команды, контракт ID/reasoning, пины, движки;
  убрать/поправить устаревшее про отсутствие Qwen4/llama.cpp.
- `CONTEXT.md`: словарь (Qwen4, basalt/strata/llama-ID, обе карты), инварианты.
- `README.md` и `docs/benchmarks.md`: новые ID, таблицы замеров Qwen4,
  ссылки на карту/ADR; historical-пометки где нужно.
- `docs/agents/` не трогать без нужды. Документы — на русском; коммиты —
  английский Conventional Commit.

Resolved when: документы обновлены, ссылки живые, Answer содержит список
файлов и коммит(ы).

## Answer
