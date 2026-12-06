# Research: сборка и запуск Strata 0.2.28 с Qwen4 в router-образе

Проверено 2026-12-06 по первоисточникам: клон `Niko1221/Strata` в `/tmp/strata-src`
(read-only), тег `v0.2.28`, `origin/main` (65 коммитов впереди), GitHub API
(release/issues/PR), файлы `engine/`, `terminal/`, `tools/docker/` из клона,
наш `router/Dockerfile`, `router/strata/*`, `router/config.d/30-strata.yaml`,
артефакты `/opt/models/Qwen4-35B-A3B-{Strata,GGUF}/`. **Собрано и запущено
вживую (без GPU-инференса):** все четыре программы собраны на хосте
(CUDA 13.3.73, gcc 15.2, cmake 4.4.3) и проверены `--version`/`--geometry`/
`--info`; `qwen4_split_gguf.py` отработал на реальном UD-Q4_K_XL (24.1 ГБ
trunk-view). Ответ одной строкой: **собирается**, но стадия `strata-build`
переписывается (дерево переехало в 0.2.16), программ теперь **четыре**
(`strata` flash_next, `strata` q4_lite, `strata-q4-lite`, `strata-vision`);
**`.strata`-паки — одна карта** (PR #8097 не смёржен), **обе карты — только
GGUF-путь** через `strata` q4_lite + `--layer-split auto`; vision для `.strata`
есть только в `main`/движке 0.1.75, а не в теге.

## 1. Версия, коммит, что изменилось в сборке

### 1.1. Точные версии (факт: git, GitHub API)

- **Тег `v0.2.28` — аннотированный объект `ea6895db0092dc6fbc6c08b2…`**
  (`git cat-file -t` → `tag`), указывает на коммит
  **`e654c31512de7dce66cd767c210ffb28d8e26fb9`** (2026-12-05 04:28:36 +0100,
  «strata launch: naming the draft layer…»). Стартовая зацепка предыдущего
  агента «тег = ea6895d» верна только как имя tag-объекта; пинить надо
  `e654c31512`.
- **Версия движка в теге:** `project(strata VERSION 0.1.75.0 …)`
  (`engine/CMakeLists.txt:13`); `strata-q4-lite --version` → `strata-q4-lite
  0.1.75.0` (проверено на собранном бинаре). Наш прод — 0.1.45.
- **`origin/main` = `209be8e61`** (2026-12-05 22:12 +0100), движок
  `0.1.75.2`. 65 коммитов вперёд; для нас существенны: `8146b8298`/`6bad54c29`
  (pictures для `strata-q4-lite`: `--vision Vision.strata`, CUDA/HIP),
  `a97fe55c7` (VRAM-reserve старта с MTP), `de8d8c508` (structured-output
  drafting, opt-in), `ecd2427a1` (serve-loop с ошибкой выходит сразу).
- **Релизные пакеты движка для v0.2.28:** `release.json` (`7c97149f4`) даёт
  `strata-q4-lite` **0.1.75 / 0.1.75.1** для CUDA13/CUDA12/HIP; Control 0.1.75.1
  включает фичи по версии установленного компонента (см. §1.5).
- **Предшественник** (`.scratch/qwen4-integration/research/02-strata-qwen4.md`)
  верно зафиксировал 0.2.26/0.2.28 и архитектуру Qwen4; здесь — сборка и запуск.

### 1.2. Upstream-путь сборки изменился в 0.2.16 (факт: `4058aa782`)

Коммит `4058aa782` «Layout move for 0.2.16» перенёс корень: **на 0.1.45**
корень `/opt/strata` — это сам движок (`CMakeLists.txt`, `setup.py`,
`Dockerfile`, `src/`, `include/`, `cmake/`, `third_party/ggml`,
`tools/vision`, `tests`, `bench`). **На 0.2.28 корня-движка больше нет**:
`app/ engine/ terminal/ docs/ tools/ .github/`; `CMakeLists.txt` →
`engine/CMakeLists.txt`, `setup.py` и `requirements*.txt` →
`terminal/`, `tools/vision` → `terminal/tools/vision`, Dockerfile →
`tools/docker/Dockerfile` (готовый пакет) и `tools/docker/Dockerfile.src`
(сборка из исходников). `git log -- Dockerfile setup.py BUILD.json` в клоне
это подтверждает (`Dockerfile => tools/docker/Dockerfile.src`).

**Следствие для нас:** наши `COPY --from=strata-src CMakeLists.txt
requirements.txt setup.py /opt/strata/`, `COPY src/`, `cmake/`, `include/`,
`third_party/ggml/`, `tools/vision/`, `tests/`, `bench/micro/`
(`router/Dockerfile:42-63`) **не найдут ни одного файла**. Стадия
`strata-build` переписывается целиком (эскиз — §6.1), логика
`setup.cmake_build` + `BUILD.json` сохраняется, но `setup` теперь
`terminal/setup.py` (`ROOT` = `terminal/`, `engine_src()` = `../engine`,
`terminal/setup.py:85,91-93`).

### 1.3. Движок теперь собирается в двух геометриях, а q4-lite — отдельным проектом

- `engine/cmake/strata_geometry.cmake` — `-DSTRATA_GEOMETRY=<name>` выбирает
  `engine/include/strata/core/geometries/<name>.hpp`; по умолчанию
  `flash_next` (Qwen3.8). В теге есть `flash_next.hpp`, `q4_lite.hpp`,
  `q4_big.hpp`, `q4_mid.hpp`, `q4_deep.hpp`.
- **`q4_lite` — это Qwen4-35B-A3B**: `q4_lite.hpp` — hidden 2048, 40 слоёв,
  16:2 головы, 256 экспертов top-8, ff 512, hc_lr 256, `n_mtp_layers = 1`
  («Qwen4-35B-A3B ships its single MTP layer inside the model file as blk.40»).
- **Два бинаря `strata`**: один `flash_next` (наши `strata-iq3`/`iq2`), второй
  `q4_lite` — для GGUF-пути Qwen4 (`terminal/strata_control/qwen4_family.py:30-33`:
  «`strata` is the qwen4exp engine at the q4_lite geometry (the Unsloth GGUF
  build) и `strata-q4-lite` — standalone host для .strata-паков»;
  `PROGRAM_BY_SOURCE_BACKEND`: `("gguf","cuda") → strata`,
  `("strata","cuda") → strata-q4-lite`).
- **`strata-q4-lite`** — **отдельный CMake-проект** `engine/src/q4lite`
  (`CMakeLists.txt`: `project(strata_q4lite)`, `STRATA_GEOMETRY=q4_lite`
  жёстко, `-DQ4LITE_CUDA_ARCH`, `-DQ4LITE_VENDORED_ZSTD`, цель
  `strata-q4-lite` из `q4_main.cpp`). Собирается **не** основным
  `engine/CMakeLists.txt` — его строит `tools/packaging/build_cuda_linux.sh`
  при `SHAPE=q4_lite` (`:63-73` того файла) или проект напрямую.
- **`strata-vision`** — `terminal/tools/vision` (0.2.16: своя Qwen-vision
  башня, без llama.cpp; `-DSTRATA_VISION_CUDA=ON|OFF`,
  `-DSTRATA_PORTABLE=OFF`).
- CMake-опции тега: `STRATA_Q6K_EXPERTS` (`engine/CMakeLists.txt:146`),
  `STRATA_NATIVE_EXPERTS` (`:182`), `STRATA_PORTABLE` (`:49`),
  `STRATA_ENABLE_CUDA` (`:95`), `STRATA_BUILD_TESTS` (`:166`). **`STRATA_MMQ_KQUANTS`
  и `STRATA_GGML_DIR` больше не существуют** (в configure — «unused-cli»;
  `STRATA_GGML_DIR` заменён на `STRATA_ORACLE_GGML_DIR` только для тестов,
  `cmake/strata_ggml.cmake:9`). Цель `strata_kq`/`libstrata_kq.so` удалена из
  дерева в 0.2.16 — в собранном нами бинаре её нет (наши `COPY`/`sha256sum`
  для неё уже условны, `router/Dockerfile:88`).

### 1.4. Требования сборки и рантайма (факт: клон + проверенная сборка)

| Компонент | Требование | Источник / проверка |
| --- | --- | --- |
| CUDA сборки | `13.0.0-devel-ubuntu24.04` (ARG `CUDA_IMAGE` upstream); 12.9 — для cuda12-пакета | `tools/docker/Dockerfile.src:31-32`; наша стадия совпадает |
| CMake | ≥ 3.24 (`cmake_minimum_required`), 3.21 у vision | `engine/CMakeLists.txt:12`, `terminal/tools/vision/CMakeLists.txt:25` |
| GCC | C++20, build-essential devel-образа; на хосте собрали gcc 15.2 | configure+build прошёл |
| CUDA-арки | `-DCMAKE_CUDA_ARCHITECTURES=120` (по умолчанию cuda.cmake ставит 120 и предупреждает) | `engine/cmake/backends/cuda.cmake:17-20` |
| Python (рантайм) | ≥ 3.10 (наши 3.14 в ubuntu:26.04); `terminal/requirements.txt` += `zstandard==0.25.0`, `pillow==13.0.0` (py≥3.11) | `terminal/requirements.txt` |
| Python (сборка) | `requirements-build.txt`: `cmake==4.4.3`, `ninja==1.13.2` | `terminal/requirements-build.txt` |
| libnccl | **не нужен**: ни `strata`, ни `strata-q4-lite`, ни `strata-vision` не линкуют (`ldd` собранных: cudart/cublas/cublasLt/gomp только); NCCL — `engine/src/tp/CMakeLists.txt:34-41` и `src/hy4flash/run`, не собираются по умолчанию | проверено `ldd` |
| FFmpeg | не линкуется (dlopen для видео), наш образ уже несёт libav*62 | как у basalt/0.1.45 |
| Рантайм-`.so` | `strata` → `libcudart/libcublas/libcublasLt.so.13`; `strata-q4-lite` → **только `libcudart.so.13`** (`CUDA_RUNTIME_LIBRARY Shared`, `q4lite/CMakeLists.txt`); vision → libgomp | `ldd` собранных |

**Проверка сборки (факт, 2026-12-06, хост):** все четыре программы собраны
`-j8` за ~2–2.5 мин каждая (main flash_next 76.0 МБ, main q4_lite 76.7 МБ
(`--geometry` → `q4_lite`), `strata-q4-lite` 57.5 МБ, `strata-vision` 0.57 МБ).
Configure требует **`engine/tests/` и `engine/bench/micro/`** даже при
`STRATA_BUILD_TESTS=OFF`: `add_executable(quant_bench
${_sq}/tests/quant/quant_bench.cpp)` безусловен (`engine/cmake/backends/quant.cmake:106`) —
без `engine/tests` configure падает «No SOURCES given to target: quant_bench»
(проверено на урезанном дереве). Это ровно та же причина, по которой в нашем
текущем Dockerfile копируются `tests/` и `bench/micro/`.

### 1.5. Гейтинг фич по ВЕРСИИ КОМПОНЕНТА, а не бинаря (важнейшая ловушка)

`terminal/strata_control/qwen4_family.py:252`:
`ENGINE_FEATURE_MIN = {"parallel": "0.1.75", "ram_reserve": "0.1.75",
"context_1m": "0.1.75", "metal_q5_q8": "0.1.74.1"}` (в `main` ещё
`"vision": "0.1.75"`). Версия читается **только из манифеста пакета**
`engine-component.json` в `STRATA_COMPONENTS_DIR/shapes/q4_lite/engine/<ver>-…/`
(`engine_has` → `shape_engine.installed` → `engine_component.scan`;
`qwen4_family.py:259-276`). **В нашем образе компонентных пакетов нет** →
`installed_engine_version()` = None → `engine_has()` = False → в теге
**выключены**: `--parallel`, `--ram-reserve-mib`, 1M-контекст `.strata`,
(в main) vision `.strata`. Работает независимо от версии только `--kv`
(`strata_kv_flag_ready` = «любой формат кроме fp16 готов», `KV_READY`
все True) и `--mtp`/Loop (`STRATA_BUILD_FLAG_READY`, `qwen4_family.py:439`:
`serve: True, mtp: True, loop: True, vision: False, parallel: False`).
**Вывод:** либо (а) собрать и положить настоящий компонентный пакет
(`tools/packaging/package_engine.py --shape q4_lite`, манифест с
`"version": "0.1.75.2"`, `"shape": "q4_lite"`, sha256 файлов), либо (б) в
конфигах не рассчитывать на гейченные флаги. `exe: "component:strata-q4-lite"`
без пакета **не разрешится** — в контейнере используем **абсолютные пути**
`exe` (server берёт их как есть: `terminal/serve/server.py:10170`).

### 1.6. Токенайзер: `extract_hf` и наши файлы (факт, проверено запуском)

`terminal/tools/strata_tokenizer.py:662` `extract_hf(model_dir, out_dir,
pre="qwen35")` превращает HF-набор в формат serve: `vocab.json`,
`merges.txt`, `token_type.json`, `tokenizer.json` (метаданные) +
`chat_template.jinja`. Прогнали на `/opt/models/Qwen4-35B-A3B-Strata/tokenizer/`
нашим venv: получили `vocab 248077, merges 247587, pre qwen35,
ignore_merges True`, round-trip `Hello, world!` → `[9419, 11, 1814, 0]` →
`Hello, world!`. `qwen4_family.TOKENIZER_FILES:383-388` пины (bytes+sha256)
**совпадают с нашими файлами** (сверили `sha256sum`: tokenizer.json
`acfb8b5f…62e`, tokenizer_config `316eca80…a9`, chat_template `33d8fe1c…e0`,
generation_config `fd7aeda4…fc`; `tiktoken.model` `0962a705…` — reference).
`tokenizer.json` в HF-репо — BPE 248044 + 33 added = 248077; GGUF несёт
248320 (с `[PAD…]`). Шаблон Qwen4 в наших файлах несёт обе сигнатуры
(`Reasoning effort is set to` и `<function={function-name}>`) → serve сам
включает `family="qwen4"` (`server.py:10225`, `qwen4_dialect.is_qwen4_template`).
**Риск (проверить смоуком):** движок объявляет `vocab=248320` (манифест
`.strata`: `q4lite/q4_manifest.hpp:24` `V = 248320`), а токенайзер serve —
248077; id ≥ 248077 из сэмплера дадут `IndexError` в `Tokenizer.token_bytes`
(`strata_tokenizer.py:498-505`) → 500. На GGUF-пути V берётся из
`tokenizer.ggml.tokens` = 248320 — та же асимметрия.

## 2. Совместимость с нашими `router/strata/*.container.json` и `strata-launch.sh`

### 2.1. Что из нашего формата конфига работает без изменений (факт: `serve/server.py`)

- `exe` (абсолютный путь — обязательное решение, §1.5), `args`, `cwd`,
  `tokenizer`, `model_name`, `log`, `lib_dirs`, `port`, `host`, `env` — всё
  читается как в 0.1.45 (`server.py:9467,10170`); `lib_dirs` попадает в
  `LD_LIBRARY_PATH` ребёнка (`child_env`, `server.py:4436`).
- Поле `gpu: [0,1]`, `gpus_asked`, `gpu_order`, `layer_split`,
  `draft_vocab` **читаются**, но для q4-lite бессмысленны (одна карта,
  §3); `layer_split` попытается добавить `--layer-split`, а этот движок
  такой флаг отвергает `exit 2` — и, тем не менее, `strata_engine_args`
  его **не передаст** (флага нет в `STRATA_SERVE_FLAGS`,
  `qwen4_family.py:446`), т.е. тихо выкинет (см. §2.3).
- `vision`-секция: для `.strata`-пака в теге `vision_ready=False` →
  `--vision` вырезается, `strata-vision` не запускается
  (`qwen4_kind.py:148-152`). Для GGUF-пути vision **работает** тем же
  `strata-vision` CPU-путём, что у нас сейчас.
- `host: "0.0.0.0"` — поддерживается (`a.host = a.host or cfg.get("host")`,
  `server.py:10030`), но без `api_key`/`allowed_hosts` работает DNS-rebinding
  защита: клиент к `Host: 127.0.0.1:<port>` проходит (`host_allowed`,
  `server.py:7739-7753`). Наши конфиги уже `0.0.0.0` + llama-swap зовёт по
  `127.0.0.1:${PORT}` — ОК.

### 2.2. Лаунчер `strata-launch.sh` — менять не нужно (кроме цели exec)

RAM-гейт (`MemAvailable < need` → `exit 1`) остаётся целиком в нашей власти:
он до запуска `server.py`, а llama-swap видит `exit 1` как быстрый отказ
(как сейчас). Меняется только строка `exec`:
`/opt/strata/.venv/bin/python /opt/strata/serve/server.py --engine strata
--config "$config" --port "$port"` остаётся верной для 0.2.28 **только если**
`server.py` лежит в `/opt/strata/serve/` (мы копируем `terminal/serve/` туда)
и venv содержит `terminal/requirements.txt` (+ `zstandard`). NB:
`strata_control` теперь импортируется напрямую (`server.py:345-358`) → в
образ обязателен `terminal/strata_control/` рядом с `serve/` (в 0.1.45 его
не было). Проверено: `import serve.server` проходит из дерева с
`serve/ + tools/ + strata_control/` (без `data/` тоже проходит — `data/`
читается только installer/Control-путями, `strata_control/models.py:276`).

### 2.3. Аргументы `.strata`-паков: что реально принимает `strata-q4-lite --serve`

Белый список `STRATA_SERVE_FLAGS` (`qwen4_family.py:446`) и парсер
`engine/src/q4lite/q4_main.cpp:127-199` совпадают; **всё прочее — `unknown
option` → exit 2** (проверено: `--expert-profile`, `--prefill`,
`--mmap-experts` отвергнуты). Реально значимые для нас:

| Наш ключ (0.1.45-конфиг) | Статус в q4-lite | Чем заменить |
| --- | --- | --- |
| `--pack` | **нет** (пак не нужен: эксперты читаются прямо из `.strata`) | убрать |
| `--native` | **нет** (это alias `--model` у движка, но `--model` и есть пак) | `--model <Tier>.strata` |
| `--ple-gguf` | **есть** | `--ple-gguf …/PLE-Q4.gguf` |
| `--max-context` | есть (alias `--max-ctx`) | `--max-ctx N` |
| `--kv` | есть (`fp16|int8|fp8|k8v4|q4_0`, по умолчанию fp16) | `--kv int8` |
| `--device`/`--gpu` | есть, **один индекс** | `--device 0` (карта без дисплея) |
| `--mtp` + `--spec K` | есть (`--spec 1..3`) | `--mtp MTP.strata --spec 2` |
| `--loop-adapter F --loop-passes 2` | есть | как есть |
| `--vram-reserve-mib` | есть (alias `--vram-reserve`, MB) | `--vram-reserve-mib 1000+` |
| `--expert-profile`, `--expert-cache` | **нет** | tier выбирается сам по свободной VRAM |
| `--prefill` | **нет** (чанк = `--chunk`/`--max-tokens`, дефолт по VRAM) | `--chunk 2048` |
| `--vram-reserve-later-mib`, `--pcie-frac`, `--spec-min-p`, `--adapt-*`, `--vision` (тег) | **нет** / accepts-and-ignores (`--spec-min-p`, `--vision` в `ignored_flag_arity`, `q4_main.cpp:95-99`) | убрать |
| `--ram-reserve-mib` | **есть в движке** (`q4_main.cpp:153`), **гейтится версией** (§1.5) → serve его не пошлёт | задать `env: STRATA_Q4_*`? нет такого; либо не задавать (движок берёт 2 ГиБ) |

**Дефолты самого движка** (`q4_main.cpp`): `--max-ctx 8192` (!), `--chunk`
по свободной VRAM карты (`1024/512/256`, `:276`), потолок чанка **4096**
(`kMaxChunk`, `:280-282`), `--ram-reserve-mib 2048` (`:122`), `--vram-reserve
640` (`:76`), `--mtp-vocab 65536`, `--kv fp16`. Т.е. `--max-ctx` **обязателен**
в конфиге, иначе 8K.

### 2.4. `.strata`-паки: какие файлы и флаги

Три пака уже на диске (`SHA256SUMS.txt` совпадает с `qwen4_family.FILES:395-402`):
Balanced 22 636 199 936 B, Ultra 28 078 309 376 B (Compact не скачан — 11.5 ГБ,
`/opt/models/Qwen4-35B-A3B-Strata/` содержит только Balanced/Ultra). Проверили
заголовки нашим бинарём: `format strata_v1.2 geometry q4_lite`, 894 trunk-тензора,
`expert directory: ok` — формат v1.2 читается тегом без миграции. `MTP.strata`
(375 МБ) — отдельный `.strata`-контейнер (не пак: `geometry` пустая,
`expert directory: BAD` — это нормально, грузится как драфтер). PLE-таблицы:
`PLE-Q4.gguf` 11.52 ГБ (IQ4_NL, `arch strata-ple`, один тензор
`per_layer_token_embd.weight [128, 160003086]`, 72 Б/строка) и `PLE-Q8_0.gguf`
21.76 ГБ (Q8_0, 136 Б/строка) — обе читаются `kPleFormats`
(`engine/src/kernels/ngram.cpp:232-247`, таблица из `PleTable::open` требует
ровно `per_layer_token_embd.weight` и формат из списка). **Row-cache/чтение**
— `--ple-io auto|direct|ram|mmap` (`q4_main.cpp:87,419-441`): `auto` =
в RAM, если влезает в остаток RAM-бюджета, иначе построчно с диска (4-КиБ
direct reads). На 59 ГиБ RAM `auto` при Balanced (эксперты ~18.5 ГиБ pinned
+ PLE 10.7) ещё влезает; при Ultra (23.5 + 10.7 + запас) — уже нет, `auto`
сам уведёт PLE на диск. Формула бюджета: `auto_ram_budget(phys) = phys −
--ram-reserve-mib` (`:122-127`).

### 2.5. GGUF-путь (Unsloth 1M): конфиг = `strata` q4_lite + `--native`/`--native-dense-gguf`

Флаги GGUF-пути (`qwen4_family.py:889-905`): `--pack <pack> --native
<trunk40.gguf> --native-dense-gguf <trunk40.gguf> --ple-gguf <shard2>
--expert-profile <40x256.bin> --expert-cache auto --prefill 4096
--vram-reserve-mib 512 [--kv int8] [--vision] --spec 2|K [--max-context N]`.
Это **другая программа** — `strata` с геометрией `q4_lite` (§1.3).
`--native-dense-gguf` обязателен и указывает trunk-view (иначе движок
добавит `--ple-gguf` в dense-список и откажется дубликатами;
`docs/QWEN4_35B.md:44-46`). `--pack` обязателен для GGUF-пути (native pack:
`--spec ≥ 2` и `--prefill` ≥ 1, `engine/src/program/generate.cpp:6027-6031`).
Подготовка: `tools/qwen4_split_gguf.py --gguf <shard1> --out trunk40.gguf`
(отработал вживую: 1021 тензор, 24.1 ГБ, «trunk 40 (+1 MTP left out),
320 splits») и `tools/iq_pack.py --gguf trunk40.gguf --out pack --compat-bf16`
(пишет `dense.bin` + `native_experts.txt` + `tokenizer/`; на 24-ГБ файле
занял > 3 мин, мы прервали по месту на /tmp — в проде делать в `/opt/models`,
нужно ~23.2 ГиБ свободных). Шард 2 = `engram/Qwen4-35B-A3B-engram-IQ4_NL.gguf_file`
(11.52 ГБ, единственный тензор `per_layer_token_embd.weight [128, 160003584]`,
`split.count=1`) или `-Q8_0` (21.76 ГБ) — **уже на диске**, равно как
`engram/…Q8_0` и `mmproj-BF16.gguf`; `UD-*/…-00002-of-00002.gguf` **не
скачаны** (в `UD-Q4_K_XL/` только shard 1) — это не блокер, шард 2
байт-идентичен engram-файлу (`GGUF_PLE_SHARDS`).

### 2.6. Чем заменить `expert-cache`/`--pack` на `.strata`-пути

Ничем: tier выбирается движком (VRAM-пул + pinned RAM + SSD-tier),
настраивается только `--vram-reserve-mib` (что оставить карте) и
`--ram-budget-mib` (гейчен версией, §1.5; без него 2 ГиБ резерва).
Вывод: **наши два `.container.json` придётся переписать** (не совместимы
по 6 флагам), а `strata-launch.sh` — нет.

## 3. Две карты: `.strata` — одна карта, GGUF — две (факт)

### 3.1. `.strata`-паки (strata-q4-lite): многокарточности НЕТ

- `strata-q4-lite` берёт **один** `--device` (`q4_main.cpp:177`; `cudaSetDevice`,
  `q4_engine.cu:191`); `--gpu 0,1` парсится `atoi` → `0` (первая карта).
  Grep `layer_split` по `engine/src/q4lite/` — **пусто**; в `main` тоже пусто
  (`git grep layer_split origin/main -- engine/src/q4lite` — нет).

### 3.2. Статус issues (GitHub API, 2026-12-06)

| Тред | Состояние | Суть |
| --- | --- | --- |
| #7880 «Dual 5080, QWEN4 not using both GPUs» | **open**, 8 комм. | root cause от nabe2030 (2026-12-05): «`.strata` packs run on `strata-q4-lite`, which had no multi-GPU code path: it takes a single integer `--device`/`--gpu` (so `--gpu 0,1` is read as `0`)»; заодно: «layer split печатается сервером, но флаги выкидываются `STRATA_SERVE_FLAGS`»; workaround — GGUF-путь, «already splits across two cards today», 2×4060 Ti: ~99 tok/s decode |
| #7959 «Qwen4 dual card not working (5080+2080)» | **open**, 0 комм. | дубль, не диагностирован |
| #8000 «q4_lite selecting both GPUs loads only one, and the wrong one» | **open**, 3 комм. | app пишет `"gpu": 1` (один индекс); 5070 Ti + 4070: 41.2 % экспертов в VRAM, pci с 13–24 ГБ/с, 16 tok/s; ожидание — multi-GPU |
| **PR #8097** «q4lite: layer split over two cards, 2-2.5x prefill…» | **open, not merged** (2 коммита, +1614) | тестировано 2×4060 Ti Ultra: все эксперты на двух картах; **но** с дефолтными packed-S8 копиями 2/5 промптов дивергят (#8075); `STRATA_Q4_NO_PACK=1` — 5/5 идентичны |

**Вывод §3: обе карты — НЕТ для `.strata`, ДА для GGUF-пути (второй `strata`,
`--layer-split auto`) — единственный сегодня работающий двухкарточный режим
Qwen4 в Strata.** Single-card fallback для `.strata`: `--device 0` (карта без
дисплея), потери — таблица §5 (Balanced/Ultra уходят в hybrid, эксперты
льются по PCIe; ориентир из #8000: 16 tok/s на 5070 Ti с 59 % экспертов в RAM).

### 3.3. Как конфигурируется двухкарточный GGUF (факт: `generate.cpp`, `qwen4_family.py`)

`--gpu 0,1` (пре-парсится в `CUDA_VISIBLE_DEVICES` до первого CUDA-вызова,
`generate.cpp:3908-3935`) + `--layer-split auto` + опционально
`--split-device D1[,D2]`; `--layer-split K` — K = номер ПЕРВОГО слоя каждой
следующей карты («24,36,42» на 4 карты, `:5050-5057`), mini K ≥ 2. Требует
`--serve`. `--peer-device` — другая механика (вторая GPU как кэш экспертов),
не совместима с `--layer-split`. `--vram-reserve-later-mib` — резерв на
поздних стадиях (`:4168`). `server.py` сам добавляет `--layer-split <value>`
из конфига (`:4100-4101`) и переупорядочивает карты для `auto` (#1352,
`ordered_gpus`) — на равных 5070 Ti порядок сохраняется. Наша карта 0 =
без дисплея (`display_active Disabled`), карта 1 — дисплейная → **head
(`--split-device` last stage) должен быть на карте 0**, если задавать вручную;
`auto` кладёт «быстрее последней», равенство → как в конфиге.

## 4. Serve-контракт (факт: `terminal/serve/`)

- **`--engine`** принимает только `mock|strata` (`server.py:9860`);
  `strata-q4-lite` — это не `--engine`, а `exe` в конфиге: сервер сам
  распознаёт программу (`qwen4_kind.is_strata_q4_exe`, `server.py:887`) и
  переключает GEN-ключи/флаги. Т.е. `--engine strata` + `exe:
  /opt/strata/engine/strata-q4-lite` для паков, `exe: …/strata(q4_lite)` для GGUF.
- **Эндпоинты**: `/v1/chat/completions`, `/v1/messages` (Anthropic),
  `/v1/responses`, `/v1/completions` (только hy4-flash), `GET /v1/models`
  (+`/v1/models/{id}`), `/props`, `/slots`, `/health`, `/api/health`,
  `/metrics`, `/v1/status`, бонусы `/tokenize`,`/detokenize`,`/apply-template`.
- **`/v1/models`**: `id` = `model_name` конфига (у нас задаём `qwen4-strata-…`),
  `object: model`, `owned_by: strata`, `max_model_len`/`context_length`,
  `limit.{context,output}`, `meta.llamaswap.max_output_tokens`,
  `architecture.input_modalities` (`text`+`image` при vision) — `server.py:8271-8277`.
  **ID в запросе** не обязан совпадать (не строгий режим): `check_model`
  отказывает только на «чужие» strata-ID (`server.py:4994-5016`); **поле
  `model` в ответе** = `svc.model` (`model_for`) — llama-swap его не
  переписывает (наш контракт §AGENTS менять не надо).
- **usage**: OpenAI-форма `prompt_tokens/completion_tokens/total_tokens/
  prompt_tokens_details.cached_tokens/completion_tokens_details.reasoning_tokens`
  (`server.py:7451-7456`); Anthropic — `input_tokens/output_tokens`. В стриме
  финальный чанк + `stream_options.include_usage` (`:8918-8921`).
- **timings** (llama.cpp-совместимые, `server_parts/core.py:407-428`):
  `cache_n, prompt_n, prompt_ms, prompt_per_token_ms, prompt_per_second,
  predicted_n, predicted_ms, predicted_per_token_ms, predicted_per_second
  [, draft_n, draft_n_accepted]` — `draft_n` есть только если движок
  прислал `drafts_offered` (q4-lite присылает в `DONE` поля 7/8,
  `q4_serve.hpp:428`; парсятся `_parse_done`, `server.py:1416`).
  `predicted_n` — сгенерированные (не SPEED-«прогноз»).
- **reasoning Qwen4** (`qwen4_dialect.py:41-46`): словарь клиента
  `none/off/minimal/disabled/false → thinking off`; `low→low`, `medium→high`,
  `high→high`, `xhigh/max/maximum→xhigh`. **Реально различаются 4 уровня:
  off/low/high/xhigh** (`EFFORT = {"xhigh","high","low","off"}`); шаблон
  Qwen4 на `medium`/`max` **падает** («raises on anything else»), поэтому их
  мапят. Принимается на top-level `reasoning_effort`, в `chat_template_kwargs`,
  `reasoning:{effort}`, Anthropic `output_config.effort`; бюджет
  (`budget_tokens`) → low(<2048)/medium→high(<8192)/high. **Невалидное
  слово → ValueError → 400** (`unknown reasoning effort …: use off, low, high
  or xhigh`). Дефолт шаблона — `high` (`qwen4_dialect.py:14`).
- **tools/`tool_choice`** (`frontend.py:1406-1452`): `auto`, `none`,
  `required`, `{"type":"function","function":{"name":N}}` (Anthropic
  `{"type":"tool","name":N}`, `{"type":"any"}`). `forced_call` **не даёт
  400**: неизвестное/несуществующее имя/`required` без tools → лог + `auto`
  («a client's odd choice must not stop its request»). `required` с одним
  инструментом → named. Парсер — Qwen3-coder XML (`<tool_call><function=…>`),
  stream-дельты tool_call есть.
- **structured output**: `text`, `json_object`, `json_schema{name,schema,
  strict}` (`serve/structured.py:123-190`); метод —
  **prompt_and_validate**, `constrained_decoding: False`
  (`server.py:5886`), т.е. НЕ грамматика движка. **С tools — работает**
  (`prepare_format(..., with_tools=bool(tools))`, директива «applies only to
  your final answer», `structured.py:179-183`); отказ только
  `response_format + MCP` (`server.py:8853`). **Наш старый тезис «structured
  + tools → 400» к 0.2.28 НЕ относится** (это было про NInfer/0.1.45-контракт).
- **vision**: `.strata` в теге — НЕТ (`vision_ready False`); в `main`/0.1.75 —
  `--vision Vision.strata` (в движке, `main` `q4_main.cpp:208`); GGUF-путь —
  `--vision` (bare) + `strata-vision` CPU/mmproj-BF16 (как сейчас).
- **Отказы/лимиты q4-lite**: `logprobs` и `logit_bias` → 400
  (`qwen4_kind.REFUSED`); `--kv` вне словаря → `--kv must be fp16,int8,fp8,
  k8v4 or q4_0` (exit 2, но serve не пошлёт невалид); prompt > ctx → 400;
  `image=` в GEN → `ERR image: this engine has no picture reader yet`;
  `min_p`/penalties поддерживаются (в GEN-ключах `q4s`,
  `server.py:1507-1530`), `top_k` капится 64.
- **Anthropic-специфика**: `thinking.budget_tokens` → уровень; Claude Code
  шлёт `output_config.effort=high` по умолчанию (`docs/LLAMA_SWAP.md:75-79`).
- **Health**: 200 `{"status":"ok","max_context":N,"model":…,"family":…,
  "images":bool,"api_key":bool,"loaded":bool,"service":"strata"}`
  (`server.py:8225-8228`); сервер биндит порт **до** загрузки движка
  (`serve(...)` → потом `svc.load()` при первом запросе/lazy), поэтому
  llama-swap `checkEndpoint: /health` видит `loaded:false` быстро, а
  `healthCheckTimeout: 600` в `router/config.yaml` покрывает холодную
  загрузку.

## 5. Память: ожидания на 2×16 ГиБ и 59 ГиБ RAM

Расчёт по `terminal/strata_control/qwen4_fit.py` (формулы движка, ESTIMATE-
константы помечены в самом файле; `WORK_GIB 1.5`, `kv int8 = 10 560 Б/токен`):

| Пак | файл | VRAM-need @128K | режим (16 ГиБ/59) | spill на RAM |
| --- | --- | --- | --- | --- |
| Compact | 11.49 ГБ | 14.9 GiB | **resident** | 0 |
| Balanced | 22.64 ГБ | 25.3 GiB | **hybrid** | 9.3 GiB |
| Ultra | 28.08 ГБ | 30.4 GiB | **hybrid** | 14.4 GiB |
| Balanced @256K | — | 28.0 GiB | hybrid | 12.0 GiB |
| Ultra @256K | — | 33.0 GiB | hybrid | 17.0 GiB |

GGUF-путь (`gguf_plan`, ctx 128K): UD-Q4_K_XL — VRAM 28.1 GiB, RAM 28.9 GiB,
hybrid (vram_min 22.0 — «вся карта» порог, у нас не достигается);
UD-IQ4_XS — 24.2/25.0; UD-Q6_K_XL — 33.5/43.7 (RAM 43.7 GiB при 59 — на грани
с OS_RESERVE 6 GiB). **PLE**: Q4 10.7 GiB, Q8 20.3 GiB; на 59 ГиБ RAM при
Ultra PLE уходит на SSD построчно (row-cache ограничен, 4-КиБ direct reads) —
это и есть «PLE на SSD и row-cache»: `--ple-io auto` решает сам, `direct`
форсирует диск, `ram`/`mmap` — в память (не советуем при Ultra).
**Page-locked RAM** = pinned эксперты (spill) + PLE, если в RAM + арена
(≈ `spill + 10.7` для Balanced ≈ 20 ГиБ, Ultra ≈ 25 ГиБ) — **меньше наших
текущих 47/36 ГиБ**, т.е. RAM-гейт можно снижать.

**RAM-гейт**: текущие пороги `48234496` (46 GiB) / `37748736` (36 GiB) KiB
(`router/config.d/30-strata.yaml:44,60`) для Qwen4 **завышены**; предложение:
Balanced — `31457280` (30 GiB), Ultra — `35651584` (34 GiB), GGUF-UD-Q4_K_XL —
`33554432` (32 GiB) как fail-fast (движок сам берёт `phys − 2 GiB`).
`MemTotal` хоста 62 318 240 KiB (59.4 GiB), `MemAvailable` сейчас
44.7 GiB — порог 30–34 GiB проходит.

**GPU1 (дисплейная)**: `.strata` на одной карте → **GPU1 вообще не
задействована** (0 MiB, красная линия ≥512 MiB соблюдена с запасом). GGUF
`--layer-split` задействует обе → на GPU1 нужен head + KV + активации;
красная линия ≥512 MiB требует `--vram-reserve-mib ≥ 1024` и проверки
`nvidia-smi` после старта; при `auto` head может попасть на дисплейную —
задавать `--split-device`/порядок явно, если мерить.

## 6. Dockerfile-интеграция и standalone

### 6.1. Эскиз стадии `strata-build` (0.2.28)

```dockerfile
FROM nvidia/cuda:13.0.0-devel-ubuntu24.04 AS strata-build
RUN apt-get update && apt-get install -y --no-install-recommends \
      build-essential ca-certificates curl libatomic1 python3 python3-pip python3-venv \
    && rm -rf /var/lib/apt/lists/*
COPY --from=strata-src engine/ /opt/strata/src/engine/          # ← новое дерево
COPY --from=strata-src terminal/setup.py terminal/requirements*.txt /opt/strata/src/terminal/
COPY --from=strata-src terminal/tools/vision/ /opt/strata/src/terminal/tools/vision/
COPY --from=strata-src terminal/third_party/ /opt/strata/src/terminal/third_party/   # если есть (gguf-py в engine/third_party)
WORKDIR /opt/strata/src/terminal
RUN python3 -m venv /opt/strata/venv && /opt/strata/venv/bin/pip install -r requirements.txt -r requirements-build.txt
ARG CUDA_ARCHITECTURES=120
# 1) strata flash_next (наши strata-iq3/iq2)
RUN /opt/strata/venv/bin/cmake -G Ninja -S /opt/strata/src/engine -B /opt/strata/build \
      -DCMAKE_BUILD_TYPE=Release -DSTRATA_ENABLE_CUDA=ON -DSTRATA_BUILD_TESTS=OFF \
      -DSTRATA_Q6K_EXPERTS=ON -DCMAKE_CUDA_ARCHITECTURES=${CUDA_ARCHITECTURES} \
 && /opt/strata/venv/bin/cmake --build /opt/strata/build --target strata -j"$(nproc)"
# 2) strata q4_lite (GGUF Qwen4): то же дерево, другая геометрия
RUN /opt/strata/venv/bin/cmake -G Ninja -S /opt/strata/src/engine -B /opt/strata/build-q4 \
      -DCMAKE_BUILD_TYPE=Release -DSTRATA_ENABLE_CUDA=ON -DSTRATA_BUILD_TESTS=OFF \
      -DSTRATA_GEOMETRY=q4_lite -DCMAKE_CUDA_ARCHITECTURES=${CUDA_ARCHITECTURES} \
 && /opt/strata/venv/bin/cmake --build /opt/strata/build-q4 --target strata -j"$(nproc)"
# 3) strata-q4-lite (.strata паки): отдельный проект
RUN /opt/strata/venv/bin/cmake -G Ninja -S /opt/strata/src/engine/src/q4lite -B /opt/strata/build-q4lite \
      -DCMAKE_BUILD_TYPE=Release -DQ4LITE_CUDA_ARCH=${CUDA_ARCHITECTURES} -DQ4LITE_VENDORED_ZSTD=ON \
 && /opt/strata/venv/bin/cmake --build /opt/strata/build-q4lite --target strata-q4-lite -j"$(nproc)"
# 4) strata-vision
RUN /opt/strata/venv/bin/cmake -G Ninja -S /opt/strata/src/terminal/tools/vision -B /opt/strata/build-vision \
      -DCMAKE_BUILD_TYPE=Release -DSTRATA_VISION_CUDA=OFF -DSTRATA_PORTABLE=OFF \
 && /opt/strata/venv/bin/cmake --build /opt/strata/build-vision --target strata-vision -j"$(nproc)"
```

Runtime-стадия (ubuntu:26.04) — COPY:
`/opt/strata/build/strata → /opt/strata/engine/strata`,
`build-q4/strata → /opt/strata/engine/strata-q4`, `build-q4lite/strata-q4-lite
→ /opt/strata/engine/strata-q4-lite`, `build-vision/bin/strata-vision →
/opt/strata/engine/`, `src/terminal/serve/ → /opt/strata/serve/`,
`src/terminal/tools/ → /opt/strata/tools/`,
`src/terminal/strata_control/ → /opt/strata/strata_control/` (**новое**),
`terminal/requirements.txt` + venv. CUDA-библиотеки уже в образе (§1.4);
`libnccl` COPY из Dockerfile **удалить** (не нужен, `ldd` пуст).

### 6.2. `router/strata/` — что менять

Новые файлы: `strata-qwen4-balanced.container.json`,
`strata-qwen4-ultra.container.json`, `strata-qwen4-ud-q4.container.json`
(`exe` = абсолютный путь к нужному бинарю, args по §2.3/§2.5, `host: 0.0.0.0`,
`tokenizer: /opt/models/Qwen4-35B-A3B-Strata/tokenizer/` (HF-набор! сервер
сам зовёт `extract_hf` при отсутствии `vocab.json` — `qwen4_tokenizer_dir`
делает это в setup, но в контейнере setup нет → **сделать конвертацию при
сборке образа** в `/opt/strata/tokenizers/qwen4/` и указать её), `lib_dirs`
как сейчас, `model_name: qwen4-strata-balanced` и т.п.).
`strata-launch.sh`: без изменений (RAM-гейт + exec `server.py`).
Пороги — по §5.

### 6.3. Standalone-запуск для бенча (проверенная форма)

```sh
# на хосте, деревья уже собраны (§1.4), LD_LIBRARY_PATH = CUDA 13.3 + (vision: libgomp)
export LD_LIBRARY_PATH=/usr/local/cuda-13.3/lib64
cd /tmp/strata-run2   # каталог с serve/ + tools/ + strata_control/ (или /opt/strata в образе)
nohup .venv/bin/python serve/server.py --engine strata \
  --config /path/qwen4-strata-balanced.json --port 8091 \
  > /tmp/qwen4-strata.log 2>&1 &
curl -fsS http://127.0.0.1:8091/health    # 200 + loaded
curl -s http://127.0.0.1:8091/v1/models | jq '.data[0].id'
kill <pid>                                 # SIGTERM → server шлёт движку QUIT (server.py:9950)
```

llama-swap запускает `cmd` без shell → путь к лаунчеру абсолютный, аргументы
по одному на строку (как сейчас); RAM-гейт fail-fast в лаунчере. Логи: наш
`log` в конфиге (`server.py:4466`), движок пишет туда же (stdout/stderr
перенаправляются `popen`, `:370`); `--appendlog`-путь = `log`.

### 6.4. Риски (для build/bench-тикетов)

1. **Гейт по версии компонента** (§1.5) — без пакета нет `--parallel`,
   `--ram-reserve-mib`, 1M, vision `.strata`; путь: либо пакет
   (`package_engine.py --shape q4_lite`), либо не рассчитывать.
2. **Четыре бинаря** вместо двух — стадия сборки в 2× дольше и образ
   +~150 МБ; по умолчанию `STRATA_BUILD_INKLING=ON` в основном дереве
   (собирает ещё `strata-inkling`) — выключить `-DSTRATA_BUILD_INKLING=OFF`
   ради времени.
3. **V токенайзера 248320 vs 248077** (§1.6) — смоук-тест на EOS/PAD id.
4. **`--max-ctx` дефолт 8192** — обязательно в конфиге.
5. **PR #8097 не смёржен** — `.strata` только одна карта; для двух карт
   бенчить GGUF-путь.
6. **iq_pack/trunk-view** — 23.2 ГиБ на диске и ~5 мин; делать в
   `/opt/models/Qwen4-35B-A3B-GGUF/prepared/`, не в `/tmp` (tmpfs 30 ГБ).
7. **Vision `.strata`** — только `main` (0.1.75.2) или ждать релиза; в теге
   `--vision` молча вырезается.
8. **`data/` в образе** — `strata_control` импортируется напрямую;
   `data/` нужна только installer/Control-путям, но безопаснее скопировать
   `terminal/data/` (4.3 МБ: `draft_vocab*.bin`, `expert-profile.bin`).

## Источники

- Клон `https://github.com/Niko1221/Strata`: тег `v0.2.28` (tag-объект
  `ea6895db0092dc6fbc6c08b2…` → коммит `e654c31512`, 2026-12-05),
  `origin/main` `209be8e61` (2026-12-05 22:12 +0100, движок 0.1.75.2);
  `engine/CMakeLists.txt`, `engine/cmake/strata_geometry.cmake`,
  `engine/cmake/backends/{cuda,quant,strata_ggml}.cmake`,
  `engine/include/strata/core/geometries/q4_lite.hpp`,
  `engine/include/strata/artifact/{model_family,gguf_reader,strata_layout}.hpp`,
  `engine/include/strata/q4lite/q4_manifest.hpp`,
  `engine/include/strata/kernels/ngram.hpp`, `engine/src/kernels/ngram.cpp`,
  `engine/src/q4lite/*` (`q4_main.cpp`, `q4_serve.hpp`, `q4_serve_batch.hpp`,
  `q4_model.hpp`, `CMakeLists.txt`, `q4_mixer_sources.cmake`),
  `engine/src/program/generate.cpp`, `engine/src/artifact/gguf_reader.cpp`,
  `terminal/setup.py`, `terminal/requirements*.txt`,
  `terminal/serve/{server.py,frontend.py,qwen4_kind.py,qwen4_dialect.py,
  structured.py,runconfig.py}` и `server_parts/{core,http_api,engines}.py`,
  `terminal/strata_control/{qwen4_family,qwen4_fit,shape_engine,
  engine_component}.py`, `terminal/tools/{strata_tokenizer.py,
  qwen4_split_gguf.py,iq_pack.py}`, `terminal/tools/vision/CMakeLists.txt`,
  `tools/docker/{Dockerfile,Dockerfile.src}`,
  `tools/packaging/{build_cuda_linux.sh,shape_build.sh,ENGINE-COMPONENT.md}`,
  `docs/{QWEN4_35B,LLAMA_SWAP,MULTI_GPU,DOCKER}.md`.
- GitHub API (2026-12-06): issues #7880 (open, 8 комм., root cause nabe2030
  2026-12-05 09:04), #7959 (open), #8000 (open, 3 комм.), PR #8097 (open,
  not merged, +1614/−?, updated 2026-12-05T23:38Z).
- Наш репозиторий: `router/Dockerfile` (строки 40-63 стадии, 88-96 COPY),
  `router/strata/{strata-iq2_xs,strata-iq3_xxs}.container.json`,
  `router/strata/strata-launch.sh`, `router/config.d/30-strata.yaml`
  (пороги 48234496/37748736), `router/docker-compose.yaml` (маунты,
  ulimits), `router/config.yaml` (`healthCheckTimeout: 600`), `AGENTS.md`.
- Артефакты: `/opt/models/Qwen4-35B-A3B-Strata/{SHA256SUMS.txt,
  Qwen4-35B-A3B-{Balanced,Ultra,MTP,Vision}.*, PLE-Q4/Q8_0, tokenizer/}`,
  `/opt/models/Qwen4-35B-A3B-GGUF/{UD-*/…-00001, engram/…, mmproj-BF16.gguf}`;
  sha256 tokenizer-файлов сверены с `qwen4_family.TOKENIZER_FILES`.
- Собранные вживую бинари (2026-12-06, CUDA 13.3.73/gcc 15.2/cmake 4.4.3):
  `strata` flash_next, `strata` q4_lite (`--geometry q4_lite`),
  `strata-q4-lite` 0.1.75.0, `strata-vision`; `--info` на Balanced/Ultra
  («format strata_v1.2, expert directory ok»), `strata-gguf --check` на
  trunk40 (арх-гард совпал), отказ `qwen4exp.block_count = 40, the kernels
  are compiled for 48` (flash_next) и обратный `48 → 40` (q4_lite);
  `qwen4_split_gguf.py` на UD-Q4_K_XL.