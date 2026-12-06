# Research: сборка и запуск Strata 0.2.x с Qwen4 в нашем образе

Status: claimed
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
