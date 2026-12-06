# Research: сборка и запуск Strata 0.2.x с Qwen4 в нашем образе

Status: resolved
Type: research
Blocked by:

## Question

(AFK, research-субагент) Как обновить **Strata** с нашего 0.1.45 до версии с
Qwen4 (0.2.26+, актуальная на момент исследования) и собрать её в
router-образе (`router/Dockerfile`, стадия `strata-build`, Ubuntu 26.04
runtime, CUDA 13.3), сохранив работу `qwen3.8-27b` (NInfer) и, по возможности,
старых strata-ID?

Конкретно:

1. **Версия и сборка.** Точный tag/commit Strata на момент исследования;
   upstream-путь сборки (`/opt/strata/Dockerfile`, `setup.py`, `BUILD.json`),
   изменился ли он относительно 0.1.45. Новые движки (`strata`,
   `strata-q4-lite`) и их артефакты; какие `COPY`/стадии нужны. Требования
   CUDA (12.9/13.0/13.3), GCC/glibc, Python/venv, `libnccl`, FFmpeg.
2. **Совместимость с 0.1.45-конфигами.** Сохранился ли family `qwen4exp`
   (Qwen3.8-Flash-Next) и формат `router/strata/*.container.json`,
   `strata-launch.sh`? Что менять в конфигах Qwen4: `--ple-gguf`,
   `--mmap-experts`, `.strata` паки (Balanced/Ultra), Unsloth GGUF (1M),
   MTP/Loop/Vision, RAM-гейт, expert-cache, `host: 0.0.0.0`.
3. **Две карты.** Актуальный статус двухкарточного режима Qwen4
   (issues #7880/#7959 и их закрытие): как конфигурируется split/peer,
   какие баги остались, что работает на 2×5070 Ti sm_120. Если двухкарточный
   режим нестабилен — зафиксировать single-card fallback.
4. **Serve-контракт.** `serve/server.py --engine strata|strata-q4-lite`,
   OpenAI/Anthropic API, `/v1/models`, streaming, usage/timings, reasoning-
   словарь Qwen4 (`none|low|medium|high|xhigh`?), tools/`tool_choice`,
   structured output, vision. Какой ID принимает и отдаёт движок.
5. **Память.** Ожидаемые page-locked RAM/VRAM для Balanced/Ultra/GGUF на
   16-GiB картах; PLE-таблица на SSD и row-cache; RAM-гейт-пороги для
   standalone и для llama-swap; влияние на GPU1.
6. **Dockerfile-интеграция и standalone-запуск.** Эскиз изменений
   `router/Dockerfile`/`router/strata/`; команда standalone-запуска для
   бенча, health-эндпоинт, остановка, логи.

Resolved when: findings — `.scratch/qwen4-deployment/research/02-strata-build.md`
с точными версиями, командами, конфигами и рисками; ответ — «собирается так,
какие паки запускаются, две карты — да/нет/как».

## Answer

**Собирается, но стадия `strata-build` переписывается, и программ теперь
четыре.** Findings — `.scratch/qwen4-deployment/research/02-strata-build.md`
(575 строк, все заявки со ссылками file:line/URL/commit).

**Версия.** Тег `v0.2.28` = tag-объект `ea6895db0092…` → коммит
`e654c31512de7dce66cd767c210ffb28d8e26fb9` (2026-12-05), движок **0.1.75.0**;
`origin/main` `209be8e61` (движок 0.1.75.2) — 65 коммитов впереди, из них
нужны vision `.strata` (`8146b8298`), VRAM-reserve с MTP (`a97fe55c7`).
Upstream-дерево переехало в 0.2.16 (`4058aa782`): `CMakeLists.txt` →
`engine/`, `setup.py`/requirements → `terminal/`, vision →
`terminal/tools/vision`, Dockerfile → `tools/docker/Dockerfile.src`; наши
`COPY` из `/opt/strata`-раскладки не находят ни одного файла.

**Программы:** `strata` flash_next (наши `strata-iq3/iq2`), `strata`
q4_lite (GGUF Qwen4, `-DSTRATA_GEOMETRY=q4_lite`), `strata-q4-lite`
(`engine/src/q4lite`, отдельный CMake-проект, `.strata`-паки),
`strata-vision` (`-DSTRATA_VISION_CUDA=OFF -DSTRATA_PORTABLE=OFF`). Всё
собрано вживую на CUDA 13.3.73/gcc 15.2: 2–2.5 мин и 57–77 МБ на бинарь;
configure требует `engine/tests/` + `engine/bench/micro/` даже при
`STRATA_BUILD_TESTS=OFF`; `STRATA_MMQ_KQUANTS`/`STRATA_GGML_DIR`/`strata_kq`
больше не существуют; libnccl/FFmpeg не нужны (только cudart+cublas+Lt).
`extract_hf` (pre=qwen35) совместим с нашим `tokenizer/` — пины SHA-256
совпали, конверсия проверена; **риск** V движка 248320 vs токенайзера 248077.

**Какие паки запускаются.** Balanced и Ultra (файлы v1.2 читаются тегом:
`expert directory: ok`), Compact не скачан; PLE-Q4 (72 Б/строка) и PLE-Q8_0
(136 Б/строка) принимаются `kPleFormats`; MTP.strata — как `--mtp` +
`--spec 2`. Флаги — **другой набор**: `--model/--ple-gguf/--max-ctx/--kv/
--device/--mtp/--spec/--loop-*/--vram-reserve-mib/--chunk/--ple-io`;
`--pack/--native/--expert-profile/--expert-cache/--prefill/
--vram-reserve-later-mib/--pcie-frac/--spec-min-p/--adapt-*` отвергаются
(exit 2) — наши два `.container.json` переписываются, `strata-launch.sh`
(RAM-гейт) — нет. **Ловушка:** `--parallel/--ram-reserve-mib/1M/vision`
гейтятся ВЕРСИЕЙ КОМПОНЕНТА из `engine-component.json`, которого в нашем
образе нет → выключены; `exe` — абсолютные пути, не `component:…`.
GGUF-путь: trunk-view (`qwen4_split_gguf.py`, отработал: 24.1 ГБ) +
`iq_pack` (~23.2 ГиБ диска) + engram-шард 2 как `--ple-gguf`, `strata`
q4_lite, `--layer-split auto`.

**Две карты: `.strata` — НЕТ, GGUF — ДА.** `strata-q4-lite` берёт один
`--device` (`--gpu 0,1` → `0`), `layer_split` в его коде нет ни в теге, ни
в main; #7880/#7959/#8000 открыты (root cause подтверждён), PR #8097
**не смёржен** и с packed-S8 дивергит 2/5 промптов. Двухкарточный режим
сегодня — только GGUF: `--gpu 0,1 --layer-split auto` (~99 tok/s decode на
2×4060 Ti). Single-card fallback: `--device 0` (карта без дисплея).

**Память.** @128K: Balanced 25.3 GiB VRAM → hybrid (9.3 GiB экспертов в
RAM), Ultra 30.4 → hybrid (14.4), Compact 14.9 → resident; GGUF UD-Q4_K_XL
28.1/28.9. Page-locked RAM ≈ 20–25 ГиБ (меньше текущих 47/36) → пороги
RAM-гейта снизить до 30/34/32 GiB. GPU1 при `.strata` не задействована
(≥512 MiB соблюдено); при GGUF-split — head на дисплейной, нужен
`--vram-reserve-mib ≥ 1024` и проверка.

**Serve.** `--engine mock|strata`, программа — по `exe`; OpenAI+Anthropic,
`/v1/models` (ID из `model_name`), streaming usage/timings
(`prompt_n/prompt_ms/predicted_n/draft_n/cache_n`), reasoning
`off|low|high|xhigh` (medium→high, max→xhigh; невалид → 400), tools
`auto/none/required/named` (невалидный → auto, не 400), structured
output = prompt_and_validate и **с tools работает** (наш тезис «400» —
устаревший), vision только GGUF/`main`, logprobs/logit_bias → 400.

**Standalone-бенч** — `serve/server.py --engine strata --config … --port N`
из дерева `serve/+tools/+strata_control/`, `LD_LIBRARY_PATH` CUDA 13.3,
health `/health`, стоп SIGTERM → QUIT, лог в `log` конфига. Эскиз
Dockerfile-стадии и список COPY — §6 findings.
