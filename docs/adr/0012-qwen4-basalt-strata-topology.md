# ADR-0012: Qwen4-35B-A3B — basalt NVFP4 и Strata 0.2.28 GGUF вместо strata-ID

Status: принято 2026-12-07 (владелец, тикеты efforts — история в git, тикет 11
«Портфель движков»); superseded by ADR-0014 (2026-12-19) — Strata выведена,
basalt остаётся единственной моделью.
Реализация и приёмка — тикеты 12–14 той же карты.

Обновление 2026-12-18: basalt переведён на v0.8.0 — ADR-0013 (peer на двух
картах, `nvfp4` KV, ctx 1048576, парковка сессий). Утверждения ниже про
basalt (одна карта, ctx 262144, пин main `a942f448`, old-form пак) —
исторические; публичные ID, Strata 0.2.28, топология и model-hooks в силе.

Дополняет ADR-0009 (безпрофильная топология остаётся) и ADR-0008 (Strata как
ребёнок llama-swap, RAM-гейт, fail fast). Superseded по составу моделей:
`strata-iq3`/`strata-iq2` (Qwen3.8, Strata 0.1.45) удалены, Strata обновлена до
0.2.28, добавлены две модели Qwen4-35B-A3B. ADR-0011 (NInfer) не затронут.

## Контекст

Карта `qwen4-deployment` проверила Qwen4-35B-A3B (MoE 35B/3B актив., engram
20B, MTP, Vision, 1M-контекст) на трёх движках на живом железе
(2× RTX 5070 Ti 16 ГиБ, 59 ГиБ RAM):

- **basalt main** (`a942f448`, v0.7.0+фиксы) — одна карта, NVFP4-пак 46.2 ГБ;
  prefill 9.4–10.5k tok/s, decode 171–189 tok/s до 256K; GPU1 не
  задействована. Пин обязателен ≥ `97c1041`: на релизе v0.7.0 наш old-form
  пак (BF16-hc) теряет хвост длинных промптов (issue #1540).
- **Strata 0.2.28** (движок 0.1.75.0) — GGUF-путь на двух картах
  (`--layer-split auto`, слои 0-22/23-39): Q4_K_XL 10.6–11.6k prefill /
  156–165 decode, Q6_K_XL 10.2–11.0k / 141–144 до 256K. `.strata`-паки
  однокарточные (PR #8097 не смёржен), 2.4k prefill и 250K не держат —
  в прод не идут.
- **llama.cpp** (`8e821c729`) — 713–738 prefill / 81–93 decode, в прод не
  идёт (эталон/fallback).
- 256K: needle-тест прошли basalt, strata-GGUF и llama.cpp; прод-
  `qwen3.8-27b` остаётся с 196608.

Решение владельца: в прод — **basalt NVFP4 (одна карта) и Strata GGUF Q6
(две карты)**; `qwen3.8-27b` остаётся обязательным с прелоадом; strata-ID
удаляются; model-hooks для Qwen4 не меняется (forced `tool_choice`
исполняется движками, effort-словари клиентские).

## Решение

1. **Публичные ID** (префиксная форма карты заменена решением владельца на
   суффиксную): `qwen4-35b-a3b-basalt` — basalt NVFP4, ctx 262144, одна карта
   (`--gpu 0`), `qwen4-35b-a3b-strata` — Strata GGUF UD-Q6_K_XL, ctx 262144,
   две карты (`--layer-split auto`). Display-имена: «Qwen4 35B A3B NVFP4
   (basalt)», «Qwen4 35B A3B Q6_K_XL (strata)».
2. **Состав движков образа** `llm-server/router:v265-capy0.16.11-qwen4`:
   NInfer v0.16.11, basalt main `a942f448`, Strata 0.2.28 `e654c31512`
   (четыре программы: `strata` flash_next, `strata` q4_lite, `strata-q4-lite`,
   `strata-vision`). llama.cpp и Strata 0.1.45 из образа удалены.
3. **Конфигурация**: `router/config.d/40-qwen4-basalt.yaml`,
   `router/config.d/50-qwen4-strata.yaml` + `router/strata/strata-qwen4-q6.container.json`;
   RAM-гейт strata — 20 ГиБ MemAvailable (fail fast); `strata-launch.sh` без
   изменений. Артефакты Qwen4 — RO-маунт `/opt/models`; подготовленные
   trunk/pack Q6 (`Qwen4-35B-A3B-GGUF/prepared/`) создаются
   `scripts/qwen4/init-qwen4-models.sh`.
4. **Топология и swap** — как в ADR-0009: все три модели в одной дефолтной
   exclusive-группе llama-swap, переключение автоматически по запросу,
   ровно один резидентный бэкенд; прелоад — `qwen3.8-27b`.
5. **model-hooks** — `models: ["qwen3.8-27b"]` без изменений (ADR-0010);
   Qwen4-запросы проходят тело байт-в-байт (Host/Origin-нормализация общая).

## Последствия

- `strata-iq3`/`strata-iq2` исчезли из `/v1/models`; внешние потребители,
  ссылавшиеся на них, переводятся на новые ID (opencode обновлён).
- Холодные старты: basalt ~8–25 c, strata ~18–29 c; `sendLoadingState:
  false` (ADR-0006) — индикатор только в логах контейнера.
- Память: basalt держит ~6.4 GiB page-locked RAM + 13 GiB VRAM на GPU0;
  strata Q6 — pinned RAM/SSD-тир, min free GPU1 1.2–1.5 GiB при 256K
  (красная линия 512 MiB соблюдена).
- Контрактные отличия (матрица тикета 09): словари effort разные
  (basalt `none|low|medium|high|max`, strata `off|low|high|xhigh`);
  structured+tools — 200 у basalt/strata; vision у strata требует
  `--vision` + `strata-vision`.
- Откат: образ `llm-server/router:v265-capy0.16.11-strata1` + прежние
  `router/*` из git (до коммита `22b47f47ef`); см.
  `docs/runbook-qwen4.md`.

## Ссылки

- Карта и тикеты efforts (research 01–03, замеры 06–08, матрица 10, решение
  11, приёмка 14) — в git-истории.
- Замеры — `docs/benchmarks.md`, скрипты подготовки — `scripts/qwen4/`.