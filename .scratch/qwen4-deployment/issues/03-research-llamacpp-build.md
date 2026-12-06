# Research: сборка и запуск llama.cpp с Qwen4 в нашем образе

Status: claimed
Type: research
Blocked by:

## Question

(AFK, research-субагент) Как вернуть **llama.cpp** в router-образ
(`router/Dockerfile`, Ubuntu 26.04 runtime, CUDA 13.3 runtime-библиотеки) с
поддержкой Qwen4-35B-A3B и запустить standalone на `127.0.0.1:<port>` для
замеров?

Конкретно:

1. **Версия и сборка.** Актуальный `ggml-org/llama.cpp` master (Qwen4 с
   #33626+): точный commit. Сборка `cmake -DGGML_CUDA=ON` на CUDA 13.3 или
   требуется обновить runtime/toolkit до 13.4/13.5? `CMAKE_CUDA_ARCHITECTURES=120`
   (sm_120). Зависимости рантайма (libgomp, libssl, libcurl, libatomic),
   размер бинарников. Эскиз стадии в `router/Dockerfile`.
2. **Запуск Qwen4.** Точная команда `llama-server` с нашими файлами:
   `--load-mode mmap --lazy-mode on -ot per_layer_token_embd=CPU`,
   `--mmproj mmproj-BF16.gguf`, engram-таблица (`--ple`/shard-имена
   `00002-of-00002` — как правильно подключить скачанные
   `engram/*.gguf_file`), `--spec-type draft-mtp --spec-draft-n-max 2`,
   `-sm layer`, `--moe-cache-mib`, `-ngl`, KV F16/BF16, `--ctx-size 262144`,
   host/port, model alias. Что обязательно, что опционально.
3. **Две карты и контекст.** Как распределяются слои/KV/эксперты на
   2×16 ГиБ; какой `--moe-cache-mib` реалистичен; укладывается ли 256K
   контекст (KV F16/BF16) и какие ограничения; поведение engram на SSD;
   красная линия GPU1.
4. **Serve-контракт.** `/v1/models`, `/v1/chat/completions`, streaming,
   `timings`/usage, reasoning (`--reasoning off`/`reasoning_effort`?), tools
   и `tool_choice` (auto/required/именованная), structured output, vision,
   ошибки невалидных значений. Что поддерживается для `qwen4exp`, а что нет.
5. **Standalone-запуск для бенча.** Команда с нашими файлами, health
   (`/health`), остановка, логи; как переключать кванты UD-Q4_K_XL /
   UD-Q6_K_XL без пересборки.
6. **Риски.** Известные баги Qwen4 в llama.cpp (issues), деградации на
   длинном контексте, MTP-приём, CJK/thinking-обрывы; что проверить в
   тикетах тестов.

Resolved when: findings — `.scratch/qwen4-deployment/research/03-llamacpp-build.md`
с точным commit, командами сборки/запуска, флагами и рисками; ответ —
«собирается так, запускается так, 256K/две карты — да/нет».

## Answer
