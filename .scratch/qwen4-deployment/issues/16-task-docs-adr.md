# Task: документация, ADR и runbook Qwen4

Status: resolved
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

Сделано 2026-12-07.

- `docs/adr/0012-qwen4-basalt-strata-topology.md` — новый ADR: портфель
  basalt NVFP4 + Strata 0.2.28 GGUF Q6, ID, пины, RAM/VRAM, откат;
  дополняет ADR-0009/0008, supersede состава моделей (ADR-0011 не затронут).
- `docs/runbook-qwen4.md` — запуск/останов, RAM-гейт 20 GiB, холодные старты,
  таблица типовых отказов, логи, красные линии, откат (образ
  `v265-capy0.16.11-strata1` + `git checkout 22b47f47ef^ -- router/`),
  откат opencode-конфига.
- `AGENTS.md` — переписан под топологию Qwen4: образ
  `router:v265-capy0.16.11-qwen4`, пины (basalt `a942f448`, Strata
  `e654c31512`), три ID, контракт reasoning/tools, движки basalt/Strata,
  команды, артефакты, ранбук; старое про «llama.cpp выключен/strata-iq3/iq2»
  заменено.
- `CONTEXT.md` — словарь: Qwen4-35B-A3B, basalt, Strata 0.2.28; model-ID и
  display-имена обновлены.
- `README.md` — описание/структура/источники/контракт/переключение/движки/
  smoke обновлены: образ, три новых ID, маунты `/opt/models`, удалены
  strata-iq3/iq2 (исторические упоминания оставлены в разделах истории).
- `docs/benchmarks.md` — новый раздел «Qwen4-35B-A3B (2026-12-07)» с таблицей
  basalt/strata-Q6/llama.cpp; прежний прогон помечен историческим.

`docs/agents/` не трогали. Документы — на русском; коммиты — английский
Conventional Commit. Ссылки проверены: ADR-0012, runbook-qwen4, карта
`.scratch/qwen4-deployment/` существуют.
