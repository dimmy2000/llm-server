# Research: сборка и запуск basalt с Qwen4 в нашем образе

Status: resolved
Type: research
Blocked by:

## Question

(AFK, research-субагент) Как собрать **basalt** с поддержкой Qwen4-35B-A3B в
наш router-образ (`router/Dockerfile`, Ubuntu 26.04 runtime, CUDA 13.3
runtime-библиотеки, glibc 2.42) и запустить скачанный
`/opt/models/Qwen4-35B-A3B-Basalt/Qwen4-35B-A3B-NVFP4.basalt` standalone на
`127.0.0.1:<port>` для замеров?

Конкретно:

1. **Версия и сборка.** Актуальный `jesdga95/basalt` на момент исследования:
   `main` или релиз 0.7.0+? Точный commit/tag. Инструкция сборки
   (`cmake -S . -B build -DBASALT_MODELS=...`), требования GCC/glibc/CMake/
   Python, CUDA (13.0/13.3/13.4), нужные runtime-библиотеки и их soname.
   Можно ли собрать в стадии `nvidia/cuda:13.0.0-devel-ubuntu24.04` и
   запустить на Ubuntu 26.04 + CUDA 13.3? Ожидаемый размер бинарника/образа.
2. **Serve-контракт.** Точная команда `basalt serve` для `.basalt`-пака:
   `--gpu 0`, `--kv int8`, `--max-context 262144`, `--drafter dflash2|mtp`,
   vision (`--vision dynamic`), слоты, host/port. OpenAI-эндпоинты
   (`/v1/models`, `/v1/chat/completions`, streaming, usage/timings),
   Anthropic-эндпоинт. Как задаётся model-ID в ответе и запросе.
3. **Reasoning / tools / structured output.** Словарь reasoning
   (`xhigh|high|low|off`, top-level или chat_template_kwargs?), выключение
   thinking, поддержка `tool_choice` (auto/required/именованная функция),
   structured output (`response_format`), streaming tool calls, ошибки
   невалидных значений. Всё — со ссылками на код/доки.
4. **Память и обе карты.** `maxGpus: 1`: подтвердить, что Qwen4 в basalt
   сегодня не умеет обе карты; есть ли экспериментальный peer/split-режим.
   Ожидаемый VRAM на 16-GiB карте, page-locked RAM, поведение PLE/engram
   (SSD-чтение), влияние на GPU1 (должна остаться свободной).
5. **Dockerfile-интеграция.** Эскиз стадии сборки/копирования в
   `router/Dockerfile`: что копировать, какие libs, как не сломать NInfer/
   Strata, как назвать бинарник. Учесть, что `llama-swap` запускает `cmd`
   без shell.
6. **Standalone-запуск для бенча.** Готовая команда и переменные окружения,
   health-эндпоинт, как остановить (SIGTERM/QUIT), где логи.

Resolved when: findings — `.scratch/qwen4-deployment/research/01-basalt-build.md`
с точными версиями, командами сборки/запуска, требованиями и рисками;
ответ — «собирается так, запускается так, обе карты — да/нет».

## Answer

**Обе карты: НЕТ** — `maxGpus: 1` (models.json), peer/split для Qwen4 «not
measured», DFlash 2 — «runs on one card»; единственный способ задействовать
GPU1 — `gpu-mode pool` (две реплики × один пак — в прод не влезает). GPU1
остаётся свободной целиком, `--gpu 0` явно в конфиге, чтобы убрать warning.

**Собирается так (v0.7.0 вышел 2026-12-06, но нужен main):**

```sh
git clone https://github.com/jesdga95/basalt && git checkout <REF>
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release -DBASALT_MODELS=qwen4exp
cmake --build build -j
```

- Пин: **main ≥ `97c10413a4`** (фикс #1540), НЕ чистый тег v0.7.0 (bf55f01d) —
  у нашего «old-form» пака (46 176 601 478 B, BF16-hyper-connections) на
  релизе теряется хвост промптов > ~3k токенов, что валит prefill-бенчи
  150k/250k. HEAD на момент research: `c4beef52` (2026-12-06).
- Стадия `nvidia/cuda:13.0.0-devel-ubuntu24.04` подходит (CUDA 13, GCC 13,
  CMake ≥ 3.24 — в devel-образе есть; `-DBASALT_MODELS` обязателен, sm_120
  — дефолт); runtime — ubuntu:26.04 без докопий: линкуются только
  `libcudart/libcublas/libcublasLt.so.13` (уже в образе из ggml-пина b10438),
  NCCL не нужен, FFmpeg не линкуется (наш libav*62 годится), RPATH нет →
  пер-модельный `env: LD_LIBRARY_PATH=/usr/local/cuda-13.3/lib64`.
- Runtime-COPY: `bin/ data/ serve/ tools/ requirements.txt` → `/opt/basalt`
  (tree фиксирован бинарником: install-root = каталог над `bin/`; venv в
  `/opt/basalt/.venv`; `data/profiles/qwen4exp-40x256.prof` обязателен —
  иначе старт с resident-экспертами падает). Python serve ≥ 3.12 (в образе
  3.14). Прирост образа ~1 ГБ.

**Запускается так:**

```sh
bin/basalt serve /opt/models/Qwen4-35B-A3B-Basalt/Qwen4-35B-A3B-NVFP4.basalt \
    --gpu 0 --kv int8 --max-context 262144 --vision dynamic \
    --host 127.0.0.1 --port 8091 --max-running 2
```

- 0.7.0: `--batch/--slots` удалены (continuous batching, до 64 слотов из
  KV-пула), `serve` отвечает сразу, `--kv int8` (рекомендация для Qwen4),
  `--max-context` до 1 048 576, drafter — DFlash 2 по умолчанию (`--drafter
  mtp` — альтернатива, `--spec 0` — off); health `/health` (503→200),
  OpenAI + Anthropic (`/v1/chat/completions`, `/v1/messages`), `timings`
  в финальном chunk стриме (`prompt_n/prompt_ms/cache_n/draft_n…`) —
  совместимо с нашим bench-протоколом; alias задаётся `--alias`, ответы
  пишут alias, запрос принимает alias или basename пака.
- Reasoning: клиентские `none|off|…|xhigh|max` → encoder `xhigh|high|low|off`
  (max→xhigh, medium→high); выключение `enable_thinking: false` (или
  `chat_template_kwargs.thinking: false`); `tool_choice` auto/none/required/
  named; `response_format` json_object/json_schema (грамматика движка);
  streaming tool calls — да. Невалидные значения — 400 с перечнем.
- Остановка SIGTERM (движку QUIT, exec — нет orphan); логи: stdout +
  `~/.cache/basalt/<id>/engine.log`; env — только
  `LD_LIBRARY_PATH=/usr/local/cuda-13.3/lib64`.
- Standalone для бенчей — **процесс на хосте** (upstream прямо предупреждает,
  что benchmark-цифры описывают native-прогон, не контейнер); сборка на хосте
  тривиальна (nvcc 13.3.73, gcc 15.2 — выше требований). В прод-образ —
  стадией по эскизу §2.3 findings.

Findings: `.scratch/qwen4-deployment/research/01-basalt-build.md`
(§1 версии/баги, §2 сборка+Dockerfile-эскиз, §3 serve-контракт,
§4 память/обе карты, §5 standalone+env/health/логи/остановка, §6 риски и
чек-лист тикета 04).
