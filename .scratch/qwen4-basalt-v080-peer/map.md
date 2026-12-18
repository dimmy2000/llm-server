# Qwen4-35B-A3B: basalt v0.8.0 — peer, nvfp4, парковка сессий, контракт по гайдам

Type: wayfinder:map
Status: closed (2026-12-18: тикеты 01–08 решены)

## Destination

Qwen4-basalt переведён на basalt v0.8.0 с официальным NVFP4-паком: peer на двух
картах (main GPU0 + peer GPU1), `nvfp4` KV, контекст 1048576, два слота,
парковка сессий (RAM 28 GiB + диск 64 GiB в `/opt/models/cache`); приёмка под
нагрузкой пройдена (два потока по 262 485 токенов, 1M-needle на ~524k), красные
линии VRAM/RAM соблюдены; документы и контракт приведены к живому API (ADR-0013).
Финальный тикет 08 привёл трёх потребителей модели к официальным гайдам Qwen4
(потолок reasoning 262144 на движке, пины и sampling-наборы omp, проверка
hindsight), проаудировал документы и закрыл карту.

## Notes

- Предшественник: карта `.scratch/qwen4-deployment/` (закрыта 2026-12-07,
  снесена 4ea28c3) — тесты движков Qwen4 и решение о портфеле (тикеты 01–17).
- Артефакты на хосте: `/opt/models/Qwen4-35B-A3B-Basalt-20261215/` (прод-пак),
  `/opt/models/Qwen4-35B-A3B-Basalt/` (откат, old-form), `/opt/models/cache/`
  (дисковый ярус парковки); доказательства приёмки — в комментариях тикетов и
  в git-истории.
- Правки движка применялись обычным `docker compose restart llama-swap`
  (`config.d/` смонтирован директорией); образ пересобирался на тикете 02
  (пин `BASALT_GIT_REF=v0.8.0`).

## Decisions-so-far

- 01 (`issues/01-new-nvfp4-pack.md`): официальный NVFP4-пак 34.4 ГБ на хосте,
  SHA-256 `09bc931b…07c0` сверен; старый пак 46.2 ГБ не тронут — точка отката.
- 02 (`issues/02-basalt-v080-image-gpu-plan.md`): образ с basalt v0.8.0;
  `--gpu-plan` для peer + nvfp4 + 1048576 — `fits` (все 10 240 экспертов в
  VRAM, два слота); запасной план `--kv int8` — 677888 при двух слотах.
- 03 (`issues/03-peer-nvfp4-switch.md`): прод-переключение на peer + nvfp4,
  два слота; публичный API сохраняет три ID, text+image и tools работают.
- 04 (`issues/04-session-parking-cache.md`): парковка сессий RAM 28 GiB / 14
  слотов + диск 64 GiB в `/opt/models/cache`; восстановление без полного
  prefill, в том числе после перезапуска движка.
- 05 (`issues/05-acceptance-context-concurrency.md`): приёмка 2026-12-18 — два
  потока по 262 485 токенов, 1M-промпт с needle на ~524k, decode 67.2 tok/s,
  красные линии соблюдены; замеры — `docs/benchmarks.md`.
- 06 (`issues/06-docs-contract.md`): документы и контракт под топологию v0.8.0
  (AGENTS.md, README.md, CONTEXT.md, ADR-0012/0013, runbook, benchmarks).
- 07 (`issues/07-q8-ngram-experiment.md`): Q8_0 n-грам таблица (Unsloth) против
  IQ4_NL — выигрыша качества нет (PPL 4.0158 → 4.0255, уровень шума), +10 ГБ
  диска и −4–5 % декода; остаётся IQ4_NL с `--ple-io direct`; замеры —
  `docs/research/0021`.
- 08 (`issues/08-qwen4-guide-contract-closeout.md`): контракт по гайдам для
  трёх потребителей (флаг бюджета 262144, пины и sampling-наборы omp, чек-лист
  hindsight), аудит документов, закрытие карты.

## Fog

- Q8_0 n-грам пак — не принят по итогам тикета 07; отдельное решение при
  смене конвертера или источника таблицы.
- Серверный потолок final-response в basalt и sampling-наборы Strata — вне
  объёма карты (изменение форка движка / отдельная карта Strata).
- Конфиг opencode и прочие клиенты — вне объёма (спека тикета 08).