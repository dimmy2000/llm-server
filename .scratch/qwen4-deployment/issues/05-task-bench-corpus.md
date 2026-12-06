# Task: подготовить корпус и скрипты замеров (40k/150k/250k)

Status: resolved
Type: task
Blocked by:

## Question

(AFK) Подготовить данные и обёртки для замеров Qwen4 по протоколу
`docs/benchmarks.md`, не зависящие от выбора движка.

Требования:

- Клон `llm-bench` (сосед `../llm-bench`, пин/патчи из
  `.scratch/llm-bench-results/`) или существующий `realdata/`: проверить
  чанки 40k/150k/200k; **досоздать 250k** (минимум 3 непересекающихся чанка)
  и проверить токены в пределах ±0.5%.
- Патчи модели-счётчика под Qwen4 (не `bench-prepare`), `depth//15` при
  необходимости; `MODEL`/`--model` задавать явно.
- Скрипты-обёртки для **прямого** запуска (host/port движка), не через
  llama-swap: prefill (3 прогона/глубина + decode-пробник), parallel
  (solo 2 + c2 3, чанки 40k), сбор `timings`/`usage` в JSON.
- README харнесса: как запускать, где сырцы, как считать минимальную
  свободную VRAM GPU1 и RAM/своп.
- Не запускать тяжёлые движки в этом тикете (только подготовка; при
  необходимости — короткий smoke на уже доступном движке).

Resolved when: чанки 40k/150k/250k готовы и проверены, скрипты лежат в
`.scratch/qwen4-deployment/harness/`, Answer содержит команды и пути.

## Answer

Сделано 2026-12-06.

**Корпус** (`../../llm-bench/realdata`, пин `bde1a22` + локальные патчи):
40k/150k/200k проверены, **250k досозданы** (`250000-{a,b,c,d1,d2,d3}`,
6 непересекающихся чанков). Токены всех использованных глубин посчитаны
**токенизатором Qwen4** (`/opt/models/Qwen4-35B-A3B-Strata/tokenizer/tokenizer.json`,
HF `tokenizers` в `harness/.venv`) — отклонение ≤ 0.5 % (250k: 248 868–250 912
при таргете 250 000); старые чанки тем же токенизатором тоже в ±0.5 % от
manifest. Для 250k добавлены книги Gutenberg (11 новых источников: anna
karenina, crime and punishment, brothers karamazov, pride and prejudice, great
expectations, ulysses, the idiot, a tale of two cities, jane eyre, david
copperfield, vanity fair) — старых 6 книг не хватало (курсоры израсходованы).
Пересечения: внутри используемых глубин (40k/150k/250k) — 0; в устаревших
120k/190k/200k осталось 15 унаследованных пересечений, Qwen4-протокол их не
использует (записано в README).

**Патчи llm-bench** (рабочая копия, не коммит): `TOKENIZER=` — офлайн-счёт
Qwen4-токенизатором (движок не нужен, `bench-prepare` не задействован);
`--ranges` понимает буквенные слоты; `ORDER` расширен книгами; warmup
`depth//15`; `JSON_OUT=` — сырые `usage`/`timings`/per-stream в JSON
(оба скрипта).

**Харнесс** — `.scratch/qwen4-deployment/harness/`:
- `bench-prefill.sh <tag> <url> <model> [outdir]` — 3 прогона/глубина +
  decode-пробник (40k/150k/250k), `prefill.log` + `prefill.json`;
- `bench-parallel.sh` — solo 2 + x2 3 на чанках 40k (слоты 200–201 / 100–105),
  `parallel.json` с per-stream метриками;
- `monitor.sh` — VRAM GPU0/GPU1, MemAvailable, swap, si/so → TSV (минимум
  свободной GPU1: `awk -F'\t' 'NR>1 && $4<min{min=$4} END{print min}'`);
- `README.md` — пути, патчи, запуск, красные линии, досчёт токенов;
- smoke обёрток на живом `qwen3.8-27b` через `:8080` (40k, 1 прогон):
  prefill 8167 tok/s, TTFT 4.9 s, JSON записан; parallel-JSON записан.

Тяжёлых Qwen4-движков в тикете не запускали (по условию).
