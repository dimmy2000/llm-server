# Предполётный A/B: baseline p2p off и готовность стенда

Type: task
Status: resolved

## Question

Зафиксировать состояние «до» и снять базовый прогон при выключенном P2P,
пока хост не менялся. Что сделать:

1. Снапшот фактов: `uname -r`, версия драйвера, `nvidia-smi topo -p2p r/w`,
   `cat /proc/cmdline` (iommu), строка старта capy-flash из
   `docker logs llama-swap` (`p2p off` / `mailbox`), free VRAM GPU0/GPU1,
   своп, `p2p-verify.sh` (ожидаемый провал по topo — зафиксировать как
   артефакт «до»).
2. Проверить готовность стенда: клон `/home/dimmy/projects/00 infra/llm-bench`
   на пине `bde1a22` с патчами из
   `.scratch/llm-bench-results/assets/04-clone-patch.diff`, чанки 40k/150k/190k
   (пересобраны в тикете 01: 200k невозможен при ctx 196608)
   на месте; `ninfer-perplexity` доступен в образе роутера.
3. Прогнать канон `llm-bench` для `qwen3.8-27b` через `:8080` без изменений
   протокола: `bench-real-prefill.sh` с `DEPTHS=40000,150000,190000`
   (`RUNS=3` + decode-пробник) и `bench-parallel-decode.py` (solo 2 прогона
   offset 0 + `--concurrency 2` 3 прогона offset 100, chunk 40k). `MODEL`
   задавать явно; резидент — qwen3.8-27b, свапов в окне замеров нет.
4. Quality smoke: `ninfer-perplexity` one-off контейнером по схеме
   `.scratch/p2p-5070ti/issues/05` (railway-филлер + корпус llama.cpp docs).
5. Во время прогонов отслеживать min free VRAM GPU1, кэш-контаминации
   (`cached_tokens`/`cache_n` = 0), FAIL/свапы/постоянный своп.

Сырые логи → `.scratch/capy-p2p-bench/assets/run-off/`; ответ — ключевые
числа (TTFT, engine tok/s, decode tok/s, parallel solo/c2, PPL) с путями к
сырцам и всеми аномалиями. Это точка «до» для A/B — без неё дельта не
интерпретируема.

## Answer

Точка «до» снята **2026-12-05, 00:16–00:45 UTC** на стеке без P2P; все три
замерных запуска завершились `exit=0`. Хост не менялся: патченные модули не
пересобирались, ребут не делался (по карте — только по отдельному
согласованию).

### (0) Снимок «до» и готовность стенда

- `uname -r` = `7.0.0-44-generic`, драйвер `615.71.09`; `/proc/cmdline`
  содержит `amd_iommu=on iommu=pt`.
- `nvidia-smi topo -p2p r/w` = **GNS** (обе карты), `p2p-verify.sh` →
  **FAIL** (0 OK-ячеек, `simpleP2P`: peer access No/No); BAR1 16384 MiB,
  dmesg без Xid/NVRM. Снимки — `snapshot.txt`, `p2p-snapshot.txt`,
  `p2p-verify.txt`.
- В логе capy-flash: `p2p off (host-staged copies)`, `captured
  all-reduces: mailbox`, `mailbox probe 0.03–0.07 ms` — транспорт
  подтверждён.
- Клон llm-bench на пине `bde1a22`, три sed-патча на месте (diff совпадает с
  `assets/04-clone-patch.diff`), `ninfer-perplexity` запускается с
  `LD_LIBRARY_PATH=/opt/ninfer/lib`. Стенд готов.

### (0a) Правка протокола: 200k → 190k (решение пользователя 2026-12-05)

Канон карты (200k) физически невыполним на текущем стеке: ctx
`qwen3.8-27b` = **196608**, чанк `200000-a.txt` = **200 434** токена, а
warmup 200k дал `HTTP 400 context_length_exceeded: 200045 > 196608`
(первая попытка сохранена в `assets/run-off/attempt1-200k/`, включая
`chunk-token-check.txt`). По решению пользователя 200k заменён на 190k.
Чанки 40k/150k/190k **пересобраны одним проходом** `prepare FORCE=1`
(патч book-plan — `assets/prepare-190k.patch`, лог — `assets/prepare-190k.log`)
+ `make-chunks --depth 40000 --ranges 0-3,100-105,200-201`
(`assets/make-chunks-190k.log`); все 18 буквенных чанков в допуске ±0.5%
(190k: 189 386–189 729), numeric-слоты пересобраны заново — текст
непересекающийся. Обе точки A/B используют этот же набор; скрипты бенча
не менялись.

### (i) Prefill + decode-пробник (engine-side, thinking off)

| глубина | TTFT ms, mean (min–max) | prefill tok/s, mean (min–max) | decode tok/s, mean | MTP accept |
| :--- | :--- | :--- | :--- | :--- |
| 40k  | 5 690 (5 677–5 700)   | 7 054.5 (7 024.3–7 081.6) | 131.5 | 19.2% |
| 150k | 40 970 (40 759–41 225) | 3 670.5 (3 663.1–3 677.4) | 110.6 | 18.1% |
| 190k | 60 845 (60 740–60 967) | 3 121.9 (3 117.1–3 127.9) | 102.1 | 17.3% |

Разбег прогонов по prefill ≤ 0.4% (190k: 3 117.1–3 127.9) — дельта на уровне
шума 3 прогонов будет видна только при > 3 %. Для сравнения с исторической
таблицей: прежний движок v0.4.6 давал 5 186/3 049/2 541 tok/s на
40k/150k/200k; новые числа — другой движок и артефакт, напрямую с
`docs/benchmarks.md` не сравниваются (задача A/B — off vs on на одном стеке).

### (ii) Parallel 40k (реальные чанки)

| режим | TTFT (ms) | decode tok/s, на поток | сумма потоков | aggregate tok/s |
| :--- | :--- | :--- | :--- | :--- |
| solo (2 прогона, offset 0 → слоты 200/201) | 5 710 / 5 723 | 127.4 (117.5–137.3) | 127.4 | 19.0 (18.8–19.2) |
| c2 (3 прогона, offset 100 → слоты 100–105) | 5 684–5 734 / 12 336–12 476 | 129.2 (117.5–158.3, 6 потоков) | 258.4 | 19.1 (18.9–19.4) |

Сумма потоков ×2.03 к solo (как и в каноне: второй поток платит очередь
префила ~+6.7 c), aggregate ×1.01 — конкурентность в агрегате не видна при
одном резидентном движке. MTP accept: solo 15.3–20.5%, c2 16.2–21.2% по
ранам. Бонусный par внутри solo-вызова (слоты 0–3, вне канона): aggregate
19.4, сумма 300.7.

### (iii) Quality smoke (p2p off)

`ninfer-perplexity`, one-off контейнер, тот же артефакт QUASAR-QAT и флаги
(`--tp 2 --devices 0,1 --kv-dtype nvfp4 --embedding-host --context 32768
--stride 2048 --prefill-chunk 1024`); скрипт `assets/ppl/run-ppl.sh off`
(на старте image ENTRYPOINT мешал — добавлен `--entrypoint`, первая ошибка
в `assets/ppl/ppl-off.log`; на замеры не повлияло):

| корпус | PPL | токенов | tok/s |
| :--- | :--- | :--- | :--- |
| railway-филлер (sanity) | 1.0123 | 29 929 | 4 626 |
| llama.cpp docs (control) | 2.7562 | 19 509 | 4 547 |

Control 2.7562 близок к 2.73 прежнего стека (другой артефакт — абсолютное
сравнение не претендует); деградаций NLL/NaN нет. Скрипт останавливает
роутер на время one-off прогона и возвращает его со статусом `qwen3.8-27b =
loaded` (после чего свапов в бенч-окне не было).

### (iv) VRAM, своп, контаминация

- GPU1 min **1 475 MiB** (168 семплов по 5 c, 00:30:08–00:44:07Z), GPU0 min
  1 973 MiB — красная линия 512 MiB держится с запасом ~963 MiB (в отличие
  от прежнего стека, где на 200k падали до 267–320 MiB).
- `cache 0 (0.0%)` во всех 35 замерных запросах; ни одного 4xx/5xx, FAIL,
  свапа или deaths движка; `swap used` 0 → 0 (постоянного свопа нет).
- dmesg: нет Xid / CUDA / NVRM-ошибок.

### (v) Файлы

- `.scratch/capy-p2p-bench/assets/run-off/`: `snapshot.txt`,
  `p2p-snapshot.txt`, `p2p-verify.txt`, `readiness.txt`, `prefill.out`,
  `parallel-solo.out`, `parallel-c2.out` (все `*.exit = 0`), `run-times.txt`,
  `vram.log`, `llama-swap-window.log`, `free-before.txt`, `free-after.txt`,
  `run-bench.sh`, `vram-monitor.sh`.
- `attempt1-200k/` — первая попытка с 200k (prefill exit=1, HTTP 400).
- `assets/ppl/` — корпуса (sha256 зафиксирован в `ppl-off.log`),
  `out-off/{railway,llamacpp}/report.json`, `out-off/*.stdout`,
  `ppl-off.log`, `run-ppl.sh` (переиспользуется тикетом 04 как `off`, так и
  `on` — только тег аргумента меняется).
- `assets/prepare-190k.patch`, `prepare-190k.log`, `make-chunks-190k.log` —
  подготовка чанков, общая для off и on.

Точка «до» готова: тикет 04 должен повторить тот же канон (`DEPTHS=40000,
150000,190000`, тот же скрипт PPL с тегом `on`) без правок скриптов, чанков
и профиля.
