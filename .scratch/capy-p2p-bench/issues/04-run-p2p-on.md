# A/B: прогон того же канона при p2p on

Type: task
Status: resolved
Blocked by: 03

## Question

Повторить протокол тикета «Предполётный A/B: baseline p2p off и готовность
стенда» byte-в-байт на том же стеке при работающем P2P, чтобы дельта
приписывалась только транспорту all-reduce:

1. Подтвердить стартовую строку `p2p on` + `captured all-reduces: copies`
   и что резидентен `qwen3.8-27b` (без свапов в окне замеров).
2. `bench-real-prefill.sh` (`DEPTHS=40000,150000,190000`, `RUNS=3` +
   decode-пробник), `bench-parallel-decode.py` (solo 2 прогона offset 0 +
   c2 3 прогона offset 100, chunk 40k), `MODEL=qwen3.8-27b` явно.
3. Quality smoke: `ninfer-perplexity` с тем же корпусом и теми же
   параметрами, что в точке «до».
4. Отслеживать min free VRAM GPU1, кэш-контаминации, FAIL/свапы, dmesg
   (Xid/NVRM); при срабатывании порогов из Notes карты — остановить и
   сообщить.

Сырые логи → `.scratch/capy-p2p-bench/assets/run-on/`; ответ — ключевые
числа в том же формате, что у тикета «до», путями к сырцам и всеми
аномалиями. Никаких правок скриптов/чанков/профиля между прогонами.

## Answer

Канон повторён **2026-12-05, 01:15–01:30 UTC** на том же стеке и тех же
чанках, что и точка «до»; все три замерных запуска `exit=0`. Скрипты
`run-bench.sh`/`vram-monitor.sh` — byte-копии из `assets/run-off/` (`diff`
пустой), чанки, профиль и скрипты бенча не трогались. Решение «держать или
откатить» **не принимается здесь** — это тикет 05 с пользователем.

### (0) Состояние «после» и готовность стенда

- `uname -r` = `7.0.0-44-generic`, драйвер `615.71.09` (патченный модуль),
  `/proc/cmdline` содержит `amd_iommu=on iommu=pt`.
- `nvidia-smi topo -p2p r/w` = **OK/OK**, `p2p-verify.sh` → **PASS**
  (`exit=0`): BAR1 16384 MiB, `simpleP2P` peer access + `Test passed`,
  dmesg без Xid/NVRM-ошибок. `assets/run-on/p2p-verify.txt`,
  `assets/run-on/snapshot.txt`.
- Строка старта движка перед окном замеров (после one-off PPL и рестарта
  роутера, 01:16:28.776): `p2p on`, `captured all-reduces: copies`,
  `eager all-reduces: direct peer copies | prefill overlap: direct peer
  lanes + slices` — ни `mailbox`, ни `host-staged`. `engine-p2p-line.txt`.
- Резидентен `qwen3.8-27b`: за всё окно 35 запросов, **0** unload/load,
  0 HTTP 4xx/5xx, 0 4xx/5xx в логе, `cache 0 (0.0%)` в каждом из 35
  (`llama-swap-window.log`). `docker compose ps` — оба сервиса healthy.

### (i) Prefill + decode-пробник (engine-side, thinking off)

| глубина | TTFT ms, mean (min–max) | prefill tok/s, mean (min–max) | decode tok/s, mean | MTP accept |
| :--- | :--- | :--- | :--- | :--- |
| 40k  | 4 984 (4 977–4 995)   | 8 054.0 (8 040.6–8 073.1) | 119.1 | 19.6% |
| 150k | 38 552 (38 371–38 765) | 3 901.5 (3 896.4–3 906.7) | 99.7 | 17.8% |
| 190k | 57 719 (57 614–57 844) | 3 291.4 (3 286.0–3 298.0) | 98.3 | 18.8% |

Дельта к точке «до»: prefill **+14.17 / +6.29 / +5.43 %**,
TTFT **−12.41 / −5.90 / −5.14 %**. Диапазоны трёх прогонов off и on не
пересекаются ни на одной глубине (разбег on ≤ 0.4 %, как и off) — прирост
prefill достоверно вне шума. Decode-пробник автоматически **ниже** baseline
(−9.43 / −9.86 / −3.72 %), но это 128-токеновый пробник с высоким разбросом:
sd off = 10.2/17.9/17.9 и on = 15.6/5.8/9.8 tok/s, т.е. разницы не
выделяются из шума 3 прогонов (макс. t ≈ 1.2). Отнести её к транспорту
нельзя; выносить на решение тикета 05.

### (ii) Parallel 40k (реальные чанки)

| режим | TTFT (ms) | decode tok/s, на поток | сумма потоков | aggregate tok/s |
| :--- | :--- | :--- | :--- | :--- |
| solo (2 прогона, offset 0 → слоты 200/201) | 5 046 / 5 046 | 117.8 (116.7–118.8) | 117.8 | 20.9 (20.8–20.9) |
| c2 (3 прогона, offset 100 → слоты 100–105) | 5 001–5 062 / 10 954–11 284 | 123.6 (100.4–310.5, 6 потоков) | 328.8 | 21.6 (20.8–22.0) |

К «до»: solo aggregate 19.0 → 20.9 (**+10 %**), c2 aggregate 19.1 → 21.6
(**+13.1 %**), сумма потоков c2 258.4 → 328.8 (+27.2 %). Второй поток по-прежнему
платит очередь префила ~+6 c. Бонусный par внутри solo (вне канона):
aggregate 21.0, сумма 245.1 (off 19.4 / 300.7). MTP accept: solo 18.3–19.7 %,
c2 17.4–45.0 % по прогонам.

### (iii) Quality smoke (p2p on)

`ninfer-perplexity`, тот же one-off контейнер, артефат и флаги, скрипт
`assets/ppl/run-ppl.sh on` без правок; sha256 корпусов совпадает с точкой «до»:

| корпус | PPL off | PPL on | токенов |
| :--- | :--- | :--- | :--- |
| railway-филлер (sanity) | 1.0123166497701188 | **1.0123166497701188** | 29 929 |
| llama.cpp docs (control) | 2.7561648519637 | **2.7561648519637** | 19 509 |

Побитовое совпадение PPL — признак корректности p2p-пути all-reduce; NLL/NaN
нет. Скорость самого PPL-скрипта (4 994 / 5 008 tok/s против 4 626 / 4 547
off) в канон дельт не входит. Роутер после прогона возвращён в
`qwen3.8-27b = loaded` (прелоад 01:16:28), свапов в бенч-окне не было.

### (iv) VRAM, своп, контаминация

- GPU1 min **1 618 MiB** (158 семплов по 5 c, 01:16:54–01:30:03Z против
  1 475 MiB в точке «до»), GPU0 min 1 977 MiB — красная линия 512 MiB
  держится с запасом ≥ 1 106 MiB.
- `cache 0 (0.0%)` во всех 35 замерных запросах; ни одного 4xx/5xx, FAIL,
  свапа или deaths движка; `Swap: 8191 0 8191` до и после окна.
- dmesg: Xid/CUDA/NVRM-ошибок нет (строка `XID 64a` — сетевая RTL8126, не
  NVIDIA).

### (v) Аномалии

1. Первый вызов `run-ppl.sh on` напрямую дал `exit=126` (файл не
   исполняемый); повторен как `bash ./run-ppl.sh on`, `exit=0`. Ни скрипт,
   ни стек затронуты не были (по этой же причине в точке «до» первая
   попытка PPL тоже была неудачной).
2. Decode-пробник численно хуже на 40k/150k — см. (i): в пределах шума
   3 прогонов, но требующий явной оценки в тикете 05 по порогу «хуже > 3 %
   вне шума».
3. В c2-прогоне 2 один поток дал 310.5 tok/s при MTP accept 74 %
   (остальные 100–136 tok/s, 14–26 %) — это раздувает «сумму потоков»
   +27 %; устойчивая метрика — aggregate +13.1 %.

### (vi) Файлы

- `.scratch/capy-p2p-bench/assets/run-on/`: `snapshot.txt`,
  `p2p-verify.txt`, `engine-p2p-line.txt`, `prefill.out`, `prefill.exit`,
  `parallel-solo.out`, `parallel-solo.exit`, `parallel-c2.out`,
  `parallel-c2.exit`, `bench-exit.txt`, `run-times.txt`, `vram.log`,
  `llama-swap-window.log`, `free-before.txt`, `free-after.txt`,
  `run-bench.sh`, `vram-monitor.sh`.
- `.scratch/capy-p2p-bench/assets/ppl/`: `ppl-on.log`, `out-on/{railway,llamacpp}/report.json`,
  `out-on/*.stdout`, `out-on/*.exit` (корпусы и `run-ppl.sh` общие с off).

Точка «после» готова: тикет 05 должен сравнить её с «до» по зафиксированным
порогам и принять решение вместе с пользователем.
