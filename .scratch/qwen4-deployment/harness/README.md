# Харнесс замеров Qwen4-35B-A3B (карта `qwen4-deployment`, тикеты 04–10)

Замеры идут **напрямую** в движок (standalone-процесс на `127.0.0.1:<port>`),
без llama-swap. Протокол — `docs/benchmarks.md` (llm-bench); корпус и обёртки
ниже от движка не зависят.

## Корпус

Клон llm-bench: `../../../../llm-bench` (сосед репозитория), пин `bde1a22` +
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
HF `tokenizers`), не `bench-prepare` и не Qwen3.8: отклонение ≤ 0.5 % на всех
глубинах (максимум 0.5 % — 250k-d3: 250 170 при таргете 250 000). Прежние
40k/150k/200k/190k/120k чанки пересчитаны тем же токенизатором — все в пределах
±0.5 % от manifest (счётчик тогда был Qwen3.8-движка; расхождения нет).

Проверка:
```bash
cd .scratch/qwen4-deployment/harness
TOKENIZER=/opt/models/Qwen4-35B-A3B-Strata/tokenizer/tokenizer.json \
  .venv/bin/python - <<'PY'
import json, pathlib
from tokenizers import Tokenizer
t = Tokenizer.from_file(pathlib.Path('/opt/models/Qwen4-35B-A3B-Strata/tokenizer/tokenizer.json').as_posix())
base = pathlib.Path('../../../llm-bench/realdata')   # поправь на абсолютный путь
man = json.load(open(base/'manifest.json'))
for k, v in man.items():
    p = base/k
    if p.exists():
        n = len(t.encode(p.read_text(encoding='utf-8')).ids)
        print(k, v['tokens'], n, f"{(n-v['tokens'])/v['tokens']*100:+.2f}%")
PY
```

Виртуальное окружение с `tokenizers`: `harness/.venv` (`python3 -m venv .venv &&
.venv/bin/pip install tokenizers`). Нужно только для сборки/проверки чанков,
движкам не требуется.

### Патчи llm-bench (рабочая копия, не коммитятся в llm-bench)

1. `bench-real-prefill-prepare.sh`, `bench-real-prefill.sh`, `make-chunks.py`:
   `"model": "bench-prepare"` → `"qwen3.8-27b"` (прежняя карта; при замерах
   Qwen4 счётчик не используется — см. п. 2/3).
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

## Сырьцы прогонов

`harness/assets/bench-<tag>/` — лог + JSON; `assets/run-<tag>/` — полный
stdout прогона и `monitor.tsv`, если снимали ресурсы. Один каталог на
движок/пак/квант.

## Красные линии и как их мерить

- GPU1 (дисплейная) ≥ 512 MiB свободной VRAM **под нагрузкой** — `monitor.sh`,
  минимум по столбцу `gpu1_free_mib`.
- Без постоянного свопа: `swap_used_mib` не растёт монотонно; `si/so` — только
  транзиентные всплески на старте.
- 59 GiB RAM: пиковый `MemAvailable` (`1 - min/1024` GiB занято) и page-locked
  (RSS движка + hugepages) — фиксировать в Answer тикета.
- `qwen3.8-27b` (прод) не должен быть сломан после всех изменений — проверка
  в тикете 14.

## Запуск прод-замеров

1. `docker compose stop llama-swap model-hooks` (вернуть после прогона).
2. Поднять выбранный движок (ticket 04: `run-<engine>.sh`).
3. `./monitor.sh assets/run-<tag>/monitor.tsv 2 &`
4. `./bench-prefill.sh <tag> http://127.0.0.1:<port> <model> assets/run-<tag>`
5. `./bench-parallel.sh <tag> http://127.0.0.1:<port> <model> assets/run-<tag>`
6. Остановить движок, `kill %1`, вернуть прод-стек.

## Strata 0.2.28 standalone (хост-дерево `~/qwen4-build/strata-run`)

Собрано из `/tmp/strata-src` (тег v0.2.28 = `e654c31512`): `build-fn/strata`
(flash_next, для старых strata-ID), `build-q4/strata` (q4_lite, GGUF-путь),
`build-q4lite/strata-q4-lite` (.strata-паки), `build-vision/bin/strata-vision`.
Дерево запуска: `engine/` + `serve/` + `tools/` + `strata_control/` + `data/`
+ `.venv` + `tokenizers/qwen4/tokenizer` (HF-набор сконвертирован
`strata_tokenizer.extract_hf`).

Конфиг `~/qwen4-build/strata-qwen4-balanced.json`: `exe …/engine/strata-q4-lite`,
`--model …/Balanced.strata --ple-gguf …/PLE-Q4.gguf --max-ctx 131072 --kv int8
--device 0 --ple-io auto --vram-reserve-mib 2048 --chunk 2048`; `tokenizer` —
сконвертированный каталог; `model_name: qwen4-strata-balanced`; порт 8092.

Запуск: `.venv/bin/python serve/server.py --engine strata --config
../strata-qwen4-balanced.json --port 8092` (LD_LIBRARY_PATH =
/usr/local/cuda-13.3/lib64).

Наблюдения живого старта (2026-12-06):
- с `--mtp MTP.strata --spec 2` при 256K: `MTP init: cudaMalloc … out of memory`
  → движок выходит; без MTP при 256K — тоже (место под elastic KV), при 128K
  без MTP — стартует (0.12/1.29 GiB KV, 51.6 % экспертов на карте).
- PLE-таблица не пиннится: `RLIMIT_MEMLOCK` = 0 у процесса (host 8 МиБ),
  движок честно уходит на чтение с диска (10.7 GiB).
- host 59 GiB RAM: Balanced hybrid — 7.67 GiB pinned + 10.7 GiB PLE → старт ок.
