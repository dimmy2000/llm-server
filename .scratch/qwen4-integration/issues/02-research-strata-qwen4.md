# Research: поддержка Qwen4-35B-A3B в Strata

Status: resolved
Type: research
Blocked by:

## Question

(AFK, research-субагент) Запускается ли Qwen4-35B-A3B в Strata
(Niko1221/Strata) — на какой версии (у нас контейнерный 0.1.45 в образе
роутера; на хосте нативная 0.1.44-линейка в `/opt/strata`), в каких форматах
весов, или поддержка в работе / отсутствует.

Конкретно:

1. **Статус upstream**: релизы GitHub после 0.1.45, issues/roadmap по Qwen4
   (архитектура `qwen4_moe`: linear+ sparse attention hybrid, MoE 256
   экспертов 8+1 актив.), changelog. Cross-ref с тикетом 01 (basalt — форк
   Strata; если Qwen4 уже в basalt — откуда взято и вернётся ли в strata).
2. **Локальные исходники** `/opt/strata` (read-only!): какой список
   поддерживаемых архитектур/модели в коде 0.1.44 (model families,
   конфиги), как устроено хранение экспертов (expert-cache, page-locked RAM),
   есть ли в нём задел под Qwen4 (engram/n-gram embedding, sparse attention,
   Gated DeltaNet).
3. **Форматы весов**: GGUF (IQ-кванты как у qwen3.8-flash-next) vs NVFP4 —
   что принимает движок для новой архитектуры, нужен ли MTP/ drafter-артефакт
   отдельно, Vision (у нас — vision gpu:false на CPU).
4. **Engram (20B n-gram)**: как Strata его держит — RAM/VRAM/SSD, влияние на
   наш RAM-бюджет (59 ГиБ, page-locked 47/36 ГиБ у текущих strata-ID).
5. **Сервер**: `serve/server.py --engine strata --config`, OpenAI API,
   reasoning-словарь движка для Qwen4 (карта модели: `xhigh|high|low|off`).

Resolved when: находки — `research/02-strata-qwen4.md`, ответ — «запускается
сегодня на версии X / в работе (что, когда) / не поддерживается (ближайший
путь)».

## Answer

Qwen4-35B-A3B **запускается на Strata v0.2.26+** (2026-12-04; актуально
v0.2.28 от 2026-12-05) — нативный upstream, движок `strata-q4-lite` (`.strata`
QAT-паки Compact/Balanced/Ultra 11,5/22,6/28,1 GB, до 512K контекста) +
`strata`-сборка под Unsloth GGUF (UD-Q4…Q8, 1M). **Не в нашем 0.1.45**: локальный
`/opt/strata` — тоже v0.1.45 (не 0.1.44, поправка к Notes), в гарде только
`qwen4exp` (Qwen3.8-Flash-Next) и `qwen35moe` (Qwen3.6-35B-A3B — ближайший
родственник, полный путь `src/qwen35` уже в 0.1.45); `qwen4_moe` (hc +
sparse-indexer + ngram + 1M) будет отказан. Engram 20B = PLE-таблица на SSD
(11,52 GB Q4 / 21,76 GB Q8_0), RAM — только row-cache О(100 МБ); NVFP4 для
Qwen4 ещё нет (issue #7840); MTP/Loop/Vision — отдельные опциональные файлы.
Баги двух-карточного режима (#7880/#7959) — учитывать в тестах 2×16 ГиБ.
Cross-ref: поддержка не из форка, а сама upstream — «вернётся ли в strata»
несостоятельно; источник Qwen4 в basalt (тикет 01) — по этой логике либо
upstream-синхронизация, либо самостоятельная портировка. Подробно:
`research/02-strata-qwen4.md`.
