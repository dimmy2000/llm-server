# Харнесс замеров Qwen4-35B-A3B (basalt v0.8.0)

Замеры идут **напрямую** в движок (standalone-процесс на `127.0.0.1:<port>`),
без llama-swap. Протокол — `docs/benchmarks.md` (llm-bench); корпус и обёртки
ниже от движка не зависят. Скрипты перенесены из закрытого усилия
`qwen4-deployment`; история — в git. Прод-параметры basalt — в
`router/config.d/40-qwen4-basalt.yaml`, решение — ADR-0013.

## Корпус

Клон llm-bench: `../../../llm-bench` (сосед репозитория), пин `bde1a22` +
локальные патчи (см. «Патчи»). Источник — Project Gutenberg, realdata/src/,
чанки — realdata/chunks/, манифест — realdata/manifest.json.

| Глубина | Файлы | Статус |
| :--- | :--- | :--- |
| 40 000 | `40000-{a,b,c,d1..d3}`, числовые слоты `0..3,100..105,200..202` | есть, сверены |
| 150 000 | `150000-{a,b,c,d1..d3}` | есть |
| 200 000 | `200000-{a,b,c,d1..d3}` | есть |
| 250 000 | `250000-{a,b,c,d1..d3}` | **досозданы 2026-12-06** |

Все чанки **используемых для Qwen4 глубин** (40k/150k/250k, 30 файлов) взаимно
непересекающиеся — проверено префиксным тестом (`text[:2000] in other`), 0
совпадений; курсоры по книгам, сборщик учитывает всё, что уже лежит на диске,
включая брошенные прошлые сборки. В старых глубинах, которые Qwen4-протокол не
использует (120k/190k/200k), есть 15 унаследованных пересечений — на наш
протокол не влияют (не запускаются в тех же прогонах); при возврате к ним их
надо пересобрать. Токены считаны
**токенизатором Qwen4** (`/opt/models/Qwen4-35B-A3B-Strata/tokenizer/tokenizer.json`,
HF `tokenizers`; каталог — исторический артефакт Qwen4, остаётся на диске), не
`bench-prepare` и не Qwen3.8: отклонение ≤ 0.5 % на всех глубинах (максимум
0.5 % — 250k-d3: 250 170 при таргете 250 000). Прежние 40k/150k/200k/190k/120k
чанки пересчитаны тем же токенизатором — все в пределах ±0.5 % от manifest
(счётчик тогда был Qwen3.8-движка; расхождения нет).

Виртуальное окружение с `tokenizers` нужно только для сборки/проверки чанков,
движкам не требуется; создать: `python3 -m venv .venv && .venv/bin/pip install
tokenizers` (`.venv` в git не попадает).

### Патчи llm-bench (рабочая копия, не коммитятся в llm-bench)

1. `bench-real-prefill-prepare.sh`, `bench-real-prefill.sh`, `make-chunks.py`:
   `"model": "bench-prepare"` → `"qwen4-35b-a3b-basalt"` (счётчик в замерах
   Qwen4 не используется — см. п. 2/3).
2. `bench-real-prefill.sh`: warmup `depth // 12 + 1` → `depth // 15 + 1`
   (иначе warmup 250k не влезает в контекст).
3. `make-chunks.py`: `TOKENIZER=<tokenizer.json>` — офлайн-счёт Qwen4-токенизатором
   (движок для сборки чанков не нужен), `--ranges` принимает буквенные слоты
   (`a,b,c,d1..d3`), `ORDER` расширен новыми книгами (anna_karenina,
   crime_and_punishment, brothers_karamazov, pride_and_prejudice,
   great_expectations, ulysses, the_idiot, a_tale_of_two_cities, jane_eyre,
   david_copperfield, vanity_fair).
4. `bench-real-prefill.sh` + `bench-parallel-decode.py`: `JSON_OUT=<file>` —
   сброс сырых `usage`/`timings`/per-stream метрик в JSON.

## Скрипты

- `bench-prefill.sh <tag> <url> <model> [outdir]` — prefill 3 прогона на
  глубину + decode-пробник (3 прогона), глубины по умолчанию
  `40k,150k,250k` (`DEPTHS=...` для другого потолка контекста). Пишет
  `<outdir>/prefill.log` и `prefill.json` (по записи на прогон: `usage`,
  `timings`, TTFT, engine/client tok/s, cached/cache_n).
- `bench-parallel.sh <tag> <url> <model> [outdir]` — canonical: solo 2 прогона
  (слоты 200–201) + x2 3 прогона (`--chunk-offset 100`, слоты 100–105),
  чанки 40k; `parallel.json` = сырые per-stream метрики обоих прогонов +
  сводка solo/c2.
- `monitor.sh <out.tsv> [2]` — сэмплер VRAM GPU0/GPU1, MemAvailable, swap,
  si/so. Минимум свободной GPU1:
  `awk -F'\t' 'NR>1 && $4<min{min=$4} END{print min}' out.tsv`.
- `MODEL`/`--model` задавать **явно**: `/v1/models` у движков может отдавать
  несколько ID или дефолт не тот.

`outdir` по умолчанию — `assets/bench-<tag>` рядом со скриптом; каталог
`assets/` игнорируется git (сырьё прогонов остаётся локальным).

## Красные линии и как их мерить

- GPU1 (дисплейная) ≥ 512 MiB свободной VRAM **под нагрузкой** — `monitor.sh`,
  минимум по столбцу `gpu1_free_mib`.
- Без постоянного свопа: `swap_used_mib` не растёт монотонно; `si/so` — только
  транзиентные всплески на старте.
- 59 GiB RAM: пиковый `MemAvailable` (`1 - min/1024` GiB занято) и page-locked
  (RSS движка + hugepages).
- `qwen4-35b-a3b-basalt` (прод) не должен быть сломан после всех изменений.

## Запуск прод-замеров

1. Из корня репозитория: `docker compose stop llama-swap` (вернуть после
   прогона).
2. Поднять basalt standalone (флаги — `router/config.d/40-qwen4-basalt.yaml`;
   примеры запуска прошлых усилий — в git-истории).
3. Из каталога `scripts/qwen4/`: `./monitor.sh assets/run-<tag>/monitor.tsv 2 &`
4. `./bench-prefill.sh <tag> http://127.0.0.1:<port> qwen4-35b-a3b-basalt assets/run-<tag>`
5. `./bench-parallel.sh <tag> http://127.0.0.1:<port> qwen4-35b-a3b-basalt assets/run-<tag>`
6. Остановить движок, `kill %1`, вернуть прод-стек.