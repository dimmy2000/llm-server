# Research: сборка и запуск basalt с Qwen4 в нашем образе

Status: claimed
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
