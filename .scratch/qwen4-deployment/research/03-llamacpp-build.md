# Research: сборка и запуск llama.cpp с Qwen4-35B-A3B в нашем образе

Проверено 2026-12-06 по первоисточникам: клон `../llama.cpp`
(`origin/master` = `8e821c7292c94a291e9b8e8ae4b4bf0debcb0e5b`, `b13033-2-g8e821c729`,
2026-12-06 18:30 +0100), **живая сборка** из этого коммита на хосте
(Ubuntu 26.04.1, gcc 15.2, CUDA toolkit 13.3.73, CMake 4.5.1) и **живой configure**
в `nvidia/cuda:13.0.0-devel-ubuntu24.04` (CMake 3.28.3, gcc 13.3, CUDA 13.0.48),
GitHub API (issues/PR), HF API и model card
`unsloth/Qwen4-35B-A3B-GGUF`, unsloth-док, наш `router/Dockerfile`,
GGUF-заголовки скачанных квантов (свой парсер, размеры тензоров по файлу).

Ответ одной строкой: **собирается** уже на CUDA 13.3 (`120` → `120a`
автоматически; CMake-гварды не выше 12.9, CI ggml-org ушёл на 13.5 только в
release-сборках) — обе карты на месте, 256K **укладывается** по KV (6.25 GiB
F16 на 262144, измерено; гибридный кэш: 30 GDN-слоёв без KV вообще), но **эксперты в 32
ГиБ VRAM не влезают** — рабочий режим это `-ot`-вынос экспертов в RAM + `--moe-cache-mib`,
поэтому обе карты нужны только под кэш экспертов и KV, а не под «слои пополам»;
главный риск — **открытые баги MTP depth≥2 (#33673) и `-fa on` на длинном
prefill (#33871)**, плюс `enable_thinking`-ловушка (#33743).

## 1. Версия и сборка

### 1.1. Точный коммит (факт, git)

- `origin/master` на 2026-12-06 18:30 +0100:
  **`8e821c7292c94a291e9b8e8ae4b4bf0debcb0e5b`** — «HIP: implement a dpp path
  for warp_prefix_inclusive_sum (#32867)», `git describe --tags` = **`b13033-2-g8e821c729`**
  (свежий `git fetch origin --tags`, локальный `master` отстаёт на 6 коммитов:
  `2ed8d0971` b13024).
- Qwen4 в master есть с `74e7f44650` «model: qwen4 (#33626)» (2026-12-03);
  `git merge-base --is-ancestor 74e7f4465 origin/master` → да. После него
  (все в master, все про нашу модель): `a105b1924` «qwen4exp : MTP eh_proj as
  one matmul over all streams and tokens (#33702)», `0a069810e` «qwen4exp :
  normalize the MTP hidden input over the full hc*n_embd width (#33778)»,
  `db7654fe6` «model : apply control vectors in qwen4exp (#33786)», плюс
  `2ed8d0971` «moe-cache : pipelined direct I/O reads of the uploaded experts
  (#33698)» — прямо про наш режим (эксперты на CPU + direct I/O из SSD).
- **Пин для образа: `8e821c7292c94a291e9b8e8ae4b4bf0debcb0e5b`** (b13033-2) —
  содержит все перечисленные qwen4exp-фиксы и #33698. Есть и **тег `b13033`**
  (`d270642232e6a6c92a5d4522a163b95efd842b1a`, 2026-12-06 18:59 +0200,
  «CUDA: skip the slots with id -1 in MUL_MAT_ID and ADD_ID (#33618)») — все
  пять qwen4exp/moe-cache-коммитов в него входят; если нужен «тег, а не SHA»,
  пиньте `b13033` (разница с `8e821c729` — только HIP-фикс #32867, нам
  нерелевантный).
- Архитектура: `LLM_ARCH_QWEN4EXP` / `"qwen4exp"` (src/llama-arch.cpp:50,
  src/llama-arch.h:54), модель — src/models/qwen4exp.cpp (72 674 B),
  инстанциация src/llama-model.cpp:384. Версия сборки: `llama-server --version`
  → `version: 1.1.1-dev (build 13035, commit 8e821c729)`, собрано gcc 15.2.

### 1.2. Сборка на CUDA 13.3 — проверено живьём (факт)

Собран `llama-server` из `8e821c729` на хосте:

```sh
cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release -DGGML_CUDA=ON \
      -DCMAKE_CUDA_ARCHITECTURES=120 -DLLAMA_BUILD_TESTS=OFF \
      -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_CURL=OFF
cmake --build build -j32 --target llama-server llama-cli
```

- `-- Found CUDAToolkit: /usr/local/cuda-13.3/... (found version "13.3.73")`;
  `-- Replacing 120 in CMAKE_CUDA_ARCHITECTURES with 120a` → собрано под
  **`120a`** (FP4 tensor cores Blackwell). Гвардов выше 12.9 нет:
  ggml/src/ggml-cuda/CMakeLists.txt:44 (`< 13` → виртуальные 50/61/70),
  :50 (`>= 11.8` → 89/90), :54-65 (`>= 12.8` → 120a-real), :67-69
  (`>= 12.9` → 103/121a); замена `12X` → `12Xa` — :86-98.
- В коде CUDA-версия проверяется только как `CUDART_VERSION >= 13000`
  (ggml-cuda.cu:487 — текст подсказки про Pascal) и `>= 12080` (quantize.cu —
  нативные NVFP4-квантователи). Обе ветки на 13.3 активны.
- **Официальные release-сборки ggml-org идут на 13.5**: `.github/workflows/release.yml:348`
  `cuda: '13.5.0'`, `docker.yml:107` `"cuda_version": "13.5.0"`,
  `ci-self-hosted-cuda.yml:53` `nvidia/cuda:13.5.0-devel-ubuntu26.04`. Это
  выбор их CI, а не требование кода — сборка на 13.3 работает.
- Не нужен CCCL из сети: `-DGGML_CUDA_CCCL_VERSION` пуст → берётся CCCL из
  toolkit (ggml/CMakeLists.txt:200; ggml-cuda/CMakeLists.txt:75-85). CI
  пинует `v3.4.3` только потому, что там CTK < 13.5 (build-cuda-ubuntu.yml:73).
- NCCL не найден (`Could NOT find NCCL ... performance for multiple CUDA GPUs
  will be suboptimal`) — это только предупреждение; для `-sm layer` NCCL не
  нужен (в отличие от Strata, копировать libnccl в образ не надо).

### 1.3. Сборка в devel-стадии нашего Dockerfile — проверено configure (факт)

`nvidia/cuda:13.0.0-devel-ubuntu24.04` (та же стадия, что у Strata):
CMake 3.28.3 из apt (≥ 3.14 минимум llama.cpp, CMakeLists.txt:1), gcc 13.3,
nvcc 13.0.48 — `cmake -DGGML_CUDA=ON -DCMAKE_CUDA_ARCHITECTURES=120` →
`Configuring done`/`Generating done` без ошибок, `Found NCCL` (в devel-образе
есть). CUDA 13.0 того же мажора, что 13.3: soname `libcudart.so.13`,
`libcublas.so.13` — наши runtime-библиотеки 13.3 в образе их удовлетворяют.
Единственный нюанс: `-DLLAMA_BUILD_UI` по умолчанию ON и тянет `ui/apps/chat`
(Node-сборка); для образа ставим `-DLLAMA_BUILD_UI=OFF` (в собранном дереве
без UI это отдельный каталог, отсутствующий при копировании исходников).

### 1.4. Рантайм-зависимости и размер (факт, `ldd`/`du` собранного бинаря)

Нужны (NEEDED) помимо нашего CUDA 13.3: `libstdc++.so.6`, `libgcc_s.so.1`,
`libssl.so.3`, `libcrypto.so.3`, `libgomp.so.1`, `libz.so.1`, `libzstd.so.1`,
`libm/libc/libdl/libpthread/librt`. `libcurl` **не нужен** (`-DLLAMA_CURL=OFF`;
с ним был бы `libcurl.so.4`, которого в ubuntu:26.04 нет). `libatomic` не
требуется. В нашем runtime-образе уже стоят `libssl3t64`, `libgomp1`,
`libatomic1`, `libcurl4t64`, плюс zlib/zstd приходят транзитивно от
python3/FFmpeg — **добавлять в apt-список нечего**, кроме, возможно,
явного `zlib1g`/`libzstd1` для детерминизма (сейчас они есть как зависимости).

Размеры (Release, shared, x86_64, `120a`):

| файл | размер |
| --- | --- |
| `libggml-cuda.so.1.2.0` | 88 MiB (`92 112 184` B) |
| `libllama-server-impl.so` | 8.0 MiB |
| `libllama-common.so.1.1.1` | 7.2 MiB |
| `libllama.so.1.1.1` | 6.0 MiB |
| `libmtmd.so.1.1.1` | 3.1 MiB |
| `libggml-cpu.so.1.2.0` | 1.7 MiB |
| `libggml-base.so.1.2.0` | 0.99 MiB |
| `libggml.so` | 59 KiB |
| `llama-server` | 31 KiB (только `main`, вся логика в `.so`) |
| **весь `build/bin`** | **117 MiB** |

Для образа достаточно `llama-server` + `lib*` (117 MiB); `llama-cli`,
`llama-mtmd-cli`, `llama-gguf-split` — по желанию (бенч-тикет может
использовать `llama-cli` для быстрых проб, но не обязан).
`RUNPATH` в собранных `.so` = путь сборки (`/tmp/llamacpp-build/build/bin`)
— артефакт CMake, в образе он станет невалидным; либо `-DCMAKE_INSTALL_RPATH`
при сборке, либо `LD_LIBRARY_PATH=/opt/llama/lib` в `env:` модели (как у
NInfer/Strata). Второй вариант проще и совпадает с house style.

### 1.5. Эскиз стадии в `router/Dockerfile` (вывод по факту)

```dockerfile
# Стадия llama.cpp: та же devel-база, что у Strata (CUDA 13.0, gcc 13),
# арх 120 → 120a; shared-сборка, UI/curl/тесты выключены.
FROM nvidia/cuda:13.0.0-devel-ubuntu24.04 AS llamacpp-build
ARG LLAMACPP_GIT_REF=8e821c7292c94a291e9b8e8ae4b4bf0debcb0e5b   # master 2026-12-06, ≥ #33626
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential ca-certificates cmake ninja-build git libssl-dev \
    && rm -rf /var/lib/apt/lists/*
RUN git clone https://github.com/ggml-org/llama.cpp /opt/llama-src \
    && git -C /opt/llama-src checkout --detach ${LLAMACPP_GIT_REF} \
    && cmake -S /opt/llama-src -B /opt/llama-src/build -G Ninja \
         -DCMAKE_BUILD_TYPE=Release -DGGML_CUDA=ON \
         -DCMAKE_CUDA_ARCHITECTURES=120 \
         -DGGML_CUDA_NCCL=OFF \
         -DCMAKE_EXE_LINKER_FLAGS=-Wl,--allow-shlib-undefined \
         -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF \
         -DLLAMA_BUILD_UI=OFF -DLLAMA_CURL=OFF \
    && cmake --build /opt/llama-src/build -j"$(nproc)" --target llama-server

# ... runtime-стадия ubuntu:26.04 без изменений ...
COPY --from=llamacpp-build /opt/llama-src/build/bin/llama-server /opt/llama/bin/
COPY --from=llamacpp-build /opt/llama-src/build/bin/libllama.so.1* /opt/llama/bin/
COPY --from=llamacpp-build /opt/llama-src/build/bin/libllama-common.so.1* /opt/llama/bin/
COPY --from=llamacpp-build /opt/llama-src/build/bin/libllama-server-impl.so /opt/llama/bin/
COPY --from=llamacpp-build /opt/llama-src/build/bin/libmtmd.so.1* /opt/llama/bin/
COPY --from=llamacpp-build /opt/llama-src/build/bin/libggml*.so.1* /opt/llama/bin/
COPY --from=llamacpp-build /opt/llama-src/build/bin/libggml.so.1* /opt/llama/bin/
```

Детали:

- **Собирать надо на 13.0-devel, а не копировать release-тарбол**: релизные
  бинарники ggml-org собраны на CUDA 13.5 и требуют `libcudart.so.13.5`/
  `libcublas.so.13.5` (их нет в нашем образе, у нас 13.3.29/13.5.1.27 —
  cublas совпадает по soname `.13`, cudart — нет: soname `libcudart.so.13`
  один, minor-совместимость есть, но release-тарбол ещё и собран под glibc
  ubuntu 24.04/newer CMake — работоспособность негарантирована). Своя сборка
  на нашей стадии — единственный проверенный путь.
- `-j"$(nproc)"` на 32 ядрах: у меня сборка только `llama-server` заняла
  ~6 минут (354 юнита, из них 300+ CUDA; основное — `fattn`/`mmq`/`mmvf`
  template-instances). Кэш слоёв Docker сделает повторные сборки дешёвыми,
  пока не меняется `LLAMACPP_GIT_REF`.
- `git clone` тянет ~1.5 GiB дерева; чтобы образ не раздувался, копируем
  только `build/bin/*` (117 MiB). Альтернатива — `git clone --depth 1
  --branch master`, но тогда пин по SHA невозможен; лучше `--filter=blob:none`
  + `checkout` пина, либо `ADD` тарбола по SHA-256 (house style llama-swap).
- `LD_LIBRARY_PATH=/opt/llama/bin:/usr/local/cuda-13.3/lib64` — в пер-модельном
  `env:` llama-swap, как у NInfer.
- **Ссылка на `libcuda.so.1`**: у `libggml-cuda.so` есть NEEDED на `libcuda.so.1`
  (driver API), которого в devel-образе нет (он появился бы только с
  nvidia-container-runtime) → `ld` падает с `undefined reference to
  cuMemAddressFree`. Upstream CI ровно это лечит флагом
  `-DCMAKE_EXE_LINKER_FLAGS=-Wl,--allow-shlib-undefined`
  (.github/workflows/build-cuda-ubuntu.yml:70). Тот же флаг нужен нашей стадии
  (проверено: без него линковка `llama-server` падает; собираем с ним).
  На хосте с драйвером этот флаг не нужен (у нас сборка прошла без него) —
  то есть он именно про Docker-стадию без GPU.
- `-DLLAMA_BUILD_UI=OFF`: UI-таргет тянет `ui/apps/chat` (Node/js, отдельный
  каталог) и падает на configure при неполном копировании дерева; для сервера
  UI не нужен (в llama-swap`e свой веб-интерфейс).
- **NCCL**: `GGML_CUDA_NCCL` дефолт ON (ggml/CMakeLists.txt:211); если NCCL
  найден в devel-образе (а он там есть — `libnccl.so`), `libggml-cuda.so`
  получает NEEDED на `libnccl.so.2` (ggml-cuda/CMakeLists.txt:183-189), и в
  runtime без NCCL бинарь **не стартует**: проверено в нашем образе —
  `error while loading shared libraries: libnccl.so.2`. Варианты: (а) печать
  стадии собирает с `-DGGML_CUDA_NCCL=OFF` (NCCL нужен только для
  multi-GPU-**tensor/row**-режимов, не для `-sm layer`); (б) в runtime уже есть
  `/opt/strata/lib/libnccl.so.2` (Strata-стадия копирует) — с
  `LD_LIBRARY_PATH=/opt/strata/lib` бинарь стартует и видит обе карты
  (проверено: `CUDA0: RTX 5070 Ti (15933 MiB, 585 MiB free)`,
  `CUDA1: … 14959 MiB free`). Рекомендую (а) — меньше скрытых зависимостей;
  (б) годится, если NCCL-путь захочется сохранить.
- **Проверка артефакта 13.0-сборки в нашем runtime (факт):** собранный в
  `nvidia/cuda:13.0.0-devel-ubuntu24.04` `llama-server` с
  `LD_LIBRARY_PATH=/opt/llama/bin:/opt/strata/lib:/usr/local/cuda-13.3/lib64`
  в образе `llm-server/router:v265-capy0.16.11-strata1` с `--gpus all`
  печатает `version: 1.1.1-dev (build 0, commit unknown)` (git-инфо нет в
  Docker-контексте — косметика) и `--list-devices` видит обе карты. То есть
  связка CUDA 13.0-сборка → 13.3-runtime (`soname .so.13`) работает; glibc
  собранного бинаря ≤ 2.38, наш runtime 2.43 — совместимо. Собранный на хосте
  бинарь (gcc 15.2) требует glibc 2.43 — тоже ок, но в devel-стадии он
  пересоберётся под gcc 13.3 (GLIBC_2.38) и станет устойчивее к смене базы.

## 2. Запуск Qwen4: точная команда

Все флаги сверены с `common/arg.cpp` **origin/master** (скачан в
`/tmp/arg-master.cpp`, 4891 строк) и подтверждены живым `--help` собранного
`llama-server`; поведение сервера проверено на CPU-инстансе (без GPU, тот же
бинарь, `-ngl 0`) — это не GPU-инференс и не мешает правилам тикета.

### 2.1. Главное про файлы: shard 00002 и `--ple`

У нас скачан **только `-00001-of-00002.gguf`** каждого кванта; второй шард —
это ровно engram-таблица (`per_layer_token_embd.weight`), и её байт-копии
лежат в `engram/`. Заголовок engram-файла (проверено своим парсером):
`split.no=0, split.count=1, split.tensors.count=882`, один тензор
`per_layer_token_embd.weight [128, 160003584]`, тип 20 = IQ4_NL. Заголовок
кванта: `split.no=0, split.count=2, split.tensors.count=912` и в нём самого
тензора PLE **нет**.

Отсюда два рабочих варианта (оба проверены загрузкой на CPU):

- **`--ple <engram-файл>` (рекомендуемый, upstream-путь #31185)** —
  `{"--ple","--shard"}` = «extra GGUF shards for the model, comma separated;
  may be given more than once; paths may live anywhere» (common/arg.cpp:3052).
  Загрузчик печатает ровно то, что нужно:
  `GGUF split ...-00002-of-00002.gguf not found, assuming it only holds the
  per-layer embedding table` + `appended extra GGUF shard .../engram-…-IQ4_NL.gguf_file
  (declared split numbering ignored)` (src/llama-model-loader.cpp:645-712,
  спец-случай `is_ple_only`; docs/models.md:38-46). Второй шард кванта может
  отсутствовать — это штатный путь.
  **Ничего не надо переименовывать и править `split.no`** (set_split.py из
  engram/README нужен только билдам старше #31185).
- Без `--ple` движок ищет `-00002-of-00002.gguf` рядом с первым и **падает**,
  если его нет («invalid split count / missing split»).

Выбор таблицы = выбор файла: `engram/Qwen4-35B-A3B-engram-{IQ4_NL,Q8_0}.gguf_file`
(на диске; BF16/Q5_1 не скачаны). Какой engram к какому кванту «родной» —
engram/README.md: IQ4_NL у UD-IQ1_S…UD-Q4_K_XL, Q8_0 у UD-Q6_K/XL и UD-Q8_K_XL;
**байт в байт та же таблица** (различаются три целых в заголовке split), т.е.
UD-Q4_K_XL с `engram-IQ4_NL` = ровно «квант + свой второй файл».
Смена таблицы на Q8_0 для 4-бит — это +10.2 GiB в RAM/SSD и −6 % KLD
(unsloth: mean KLD 0.0352 против 0.0375), т.е. апгрейд качества, не
обязательность.

### 2.2. Флаги: что обязательно, что опционально (факт, arg.cpp)

| флаг | статус | факт/источник |
| --- | --- | --- |
| `-m <shard1>` | **обязательно** | `-m/--model` (arg.cpp:3043); именно **первый** шард — иначе `illegal split file idx` (llama-model-loader.cpp:608) |
| `--ple <engram>` | **обязательно у нас** | второго шарда на диске нет; алиас `--shard` (arg.cpp:3052) |
| `--load-mode mmap` | **обязательно** для lazy | `-lm` (arg.cpp:2678), значения `auto/none/mmap/mlock/mmap+mlock/dio`; lazy требует mmap (arg.cpp:2697) |
| `--lazy-mode on` | **обязательно** (у нас) | `-lzm` (arg.cpp:2697): «on: read rows … from disk on demand … (requires mmap)»; `auto` = только тензоры > 4 GiB (loader:1194 `auto_min_size = 4 GiB`) — наша таблица 10.99 GiB попадает и в auto, но `on` надёжнее и совпадает с гайдом; в логе подтверждено `tensor per_layer_token_embd.weight (size = 10986 MiB) lazy read enabled` |
| `-ot per_layer_token_embd=CPU` | **обязательно** (у нас) | `-ot/--override-tensor` (arg.cpp:2741); имя буфера `CPU` из списка `ggml_backend_buft_name` (arg.cpp:246-254) — иначе таблица уедет в VRAM (10.99 GiB!) или в CPU-репак |
| `--mmproj <mmproj-BF16.gguf>` | опционально (нужно для vision) | `-mm/--mmproj` (arg.cpp:2565), проектор отдельным GGUF; 902 822 144 B на диске |
| `-ngl` | нужно задать явно (`all`/`999`) | `-ngl/--gpu-layers`, `auto`/`all`/число (arg.cpp:2797); дефолт — `auto` c `--fit on` |
| `-sm layer` | опционально (дефолт) | `-sm/--split-mode` `{none,layer,row,tensor}`, layer — дефолт, «split layers and KV across GPUs (pipelined)» (arg.cpp:2815) |
| `--moe-cache-mib N` | **ключевой** для нас | arg.cpp:2764, «GPU cache size in MiB for the MoE experts kept in the CPU; with multiple GPUs, it is split among them like the layers (--tensor-split); default 0» |
| `--spec-type draft-mtp --spec-draft-n-max N` | опционально (скорость) | arg.cpp:4357 и :4223; `draft-mtp` в списке типов (common/speculative.cpp:76); при этом типе `load_mtp` включается сам (common/common.cpp:1727) и `llama-server` строит MTP-контекст из той же модели (`creating MTP draft context against the target model`, speculative.cpp:3278-3285) |
| `-fa on` | **наше решение**, см. риски | `-fa/--flash-attn [on|off|auto]` (arg.cpp:1746); дефолт `auto`; KV f16 + FA — то, что ломается в #33871 |
| `-ctk f16 -ctv f16` | опционально (дефолт) | arg.cpp:2433/2451; списки типов — `kv_cache_types`; **FP8 (f8_e4m3) для qwen4exp запрещён**: `FP8 cache is not supported for architecture 'qwen4exp'` (src/llama-context.cpp:4551-4563) |
| `-c N` | нужно задать явно | arg.cpp:1630; `-c 0` = «из модели» + `fit_params_min_ctx = UINT32_MAX` (= полный 1M, не влезет) |
| `--host 127.0.0.1 --port N` | нужно | arg.cpp:3339/3355 |
| `-a/--alias <id>` | нужно для llama-swap | arg.cpp:3019, «set model name aliases, comma-separated»; без него `id` в `/v1/models` = полный путь (проверено на CPU-инстансе: `"id": "/opt/models/…-00001-of-00002.gguf"`) |
| `-np/--parallel N` | **1** для бенча | arg.cpp:2531; у `llama-server` дефолт `-1` = **auto → 4 слота + `kv_unified=true`** (common/arg.cpp:1394, tools/server/server.cpp:141-145; в логе `n_slots = 4, kv_unified = 'true'`), т.е. без `-np` получаем 4 слота на общий пул `-c`; для замеров ставим `-np 1` (и `-c` = вся длина) |
| `--jinja` | нужно для tools/шаблона | arg.cpp:3754; дефолт ON (`use_jinja`), но в `cmd` лучше явно |
| `-fit off` | рекомендую для замеров | `-fit/--fit` дефолт ON (common.h:505): движок сам подгоняет `-ngl`/`-ts`/`-ot`/`-c` под свободную VRAM — для воспроизводимых замеров выключаем (`fit.cpp:550-576`: при заданных `n_gpu_layers`/`ts`/`tensor_buft_overrides` fit всё равно абортит с warning, т.е. наши явные `-ngl/-ot` его уже нейтрализуют, но `-c` он может урезать) |

### 2.3. Итоговая команда (UD-Q4_K_XL, две карты, engram IQ4_NL)

```sh
/opt/llama/bin/llama-server \
  -m /models/Qwen4-35B-A3B-GGUF/UD-Q4_K_XL/Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf \
  --ple /models/Qwen4-35B-A3B-GGUF/engram/Qwen4-35B-A3B-engram-IQ4_NL.gguf_file \
  --mmproj /models/Qwen4-35B-A3B-GGUF/mmproj-BF16.gguf \
  --load-mode mmap --lazy-mode on -ot per_layer_token_embd=CPU \
  -ngl all -sm layer -ts 1,1 \
  -c 262144 -ctk f16 -ctv f16 -fa on \
  --spec-type draft-mtp --spec-draft-n-max 2 \
  --moe-cache-mib <N> -fit off -np 1 \
  -a llama-qwen4-ud-q4 --host 127.0.0.1 --port 8082 --jinja
```

Порядок «обязательное / опциональное»: без `-m/--ple/--load-mode mmap/--lazy-mode on
/-ot` движок либо не стартует, либо съест 11 GiB VRAM на таблицу; `-ngl/-c/-fa/-np`
— параметры производительности и памяти, которые мы фиксируем для замеров;
`--moe-cache-mib`, `--spec-*`, `--mmproj` — опциональные ускорители/фичи.

## 3. Две карты и контекст

### 3.1. Что реально занимает память (факт, размеры тензоров из GGUF)

Модель — 41 блок: 40 слоёв + MTP-блок (`nextn_predict_layers = 1`), гибрид
30 Gated-DeltaNet (линейных) + 11 полного QSA-внимания (индексы
`3,7,…,39` + MTP-блок, `full_attention_interval = 4`); у QSA
`compress_ratio = 4` на всех 11 слоях, `indexer.top_k = 2048`,
`head_count_kv = 2`, `key=value=256`.

Раскладка весов по типам тензоров (свой парсер заголовка, точные размеры
data-секции):

| квант | эксперты | attn/linear | embd+output | ffn прочее | shared exp | MTP | всего (shard1) |
| --- | --- | --- | --- | --- | --- | --- | --- |
| UD-IQ4_XS | 16.77 GiB (87.8 %) | 1.25 | 0.72 | 0.23 | 0.13 | 0.01 | **19.10 GiB** |
| UD-Q4_K_XL | 20.44 GiB (88.8 %) | 1.53 | 0.66 | 0.25 | 0.13 | 0.01 | **23.01 GiB** |
| UD-Q6_K_XL | 25.41 GiB (89.6 %) | 1.54 | 1.01 | 0.25 | 0.13 | 0.01 | **28.35 GiB** |
| UD-Q8_K_XL | 33.38 GiB (88.4 %) | 2.76 | 1.01 | 0.33 | 0.24 | 0.02 | **37.74 GiB** |

Эксперты одного слоя: `ffn_{gate,up,down}_exps` = 416 MiB (IQ4_XS),
464 (Q4_K_XL), 630 (Q6_K_XL), 816 (Q8_K_XL) на 41 блок → 16.7 / 18.6 / 25.2 /
32.7 GiB. Это **основной** объём, и он не помещается в 32 ГиБ VRAM ни в одном
кванте (даже IQ4_XS: 16.7 GiB экспертов + 1.25 attn + 6.25 KV на 256K > 24).

### 3.2. KV-кэш — измерено на живом инстансе (факт)

CPU-инстанс (`-ngl 0 -c 32768`, шард1+`--ple`, лог `/tmp/cpu-probe2.log`):

```
llama_kv_cache: size = 640.00 MiB (32768 cells, 10 layers, 4/1 seqs), K (f16): 320, V (f16): 320
llama_memory_recurrent: size = 252.38 MiB (4 cells, 40 layers, 4 seqs), R/S/P f32
operator(): creating indexer KV cache, size = 32768 cells
llama_kv_cache: size = 160.00 MiB (32768 cells, 10 layers), K (f16): 160, V: 0
```

Итого **25.0 KiB на токен** (640+160 MiB / 32768) — это K+V 10 полных слоёв
плюс indexer-K (4 головы × 128 × f16 = 2 KiB/токен на 10 слоёв). Линейные
слои держат **фиксированный** recurrent-state (252 MiB на 4 seq независимо от
длины), а не KV. Отсюда:

| контекст | KV f16 | + recurrent | итого KV/state |
| --- | --- | --- | --- |
| 32 768 | 0.78 GiB | 0.25 GiB | ~1.03 GiB |
| **262 144** | **6.25 GiB** | 0.25 | **~6.5 GiB** |
| 1 048 576 | 25.00 GiB | 0.25 | ~25.25 GiB |

Т.е. **256K по KV укладывается** (6.5 GiB против 32 ГиБ VRAM), и даже 1M
теоретически возможен по KV (25 GiB — уже впритык ко всей VRAM).
`-ctk q8_0 -ctv q8_0` дал бы ~3.3 GiB на 256K (KV-тип q8_0 есть в
`kv_cache_types`; FP8/NVFP4 для qwen4exp запрещены — llama-context.cpp:4551),
но требует FA и бьётся с #33871 (см. риски). Наш дефолт — f16.

### 3.3. Как распределяются слои и эксперты на 2×16 ГиБ

- `-sm layer` (дефолт): слои и KV делятся **последовательно пополам**
  (pipelined), `-ts 1,1` — равные доли; `--moe-cache-mib` делится «like the
  layers (--tensor-split)» (arg.cpp:2764) — т.е. половина кэша на карту.
- Полностью в VRAM не влезает ничего: минимальный квант (IQ4_XS) — 19.1 GiB
  весов + 6.5 KV > 32 ГиБ, а на дисплейной GPU1 ещё и рабочий стол
  (сейчас занято 13957/14715 MiB двумя прод-движками, но после их остановки
  GPU1 отдаст ~15.2 GiB с учётом дисплея).
- Рабочая схема — **эксперты в RAM, всё остальное в VRAM**:
  `-ot 'ffn_(gate|up|down)_exps=CPU'` (или `-cmoe` / `-ncmoe N`) +
  `--moe-cache-mib N` — тогда в VRAM живут attn/linear/embd/MTP (~1.5–2.9 GiB
  на карту при layer-split), KV (6.5 GiB на 256K, тоже пополам) и кэш
  экспертов; эксперты читаются из RAM/SSD по требованию.
  Точные ручки: `-cmoe/--cpu-moe` = все эксперты в CPU по встроенному regex
  `\.ffn_(up|down|gate|gate_up)_(ch|)exps` (common/common.h:1296,
  arg.cpp:2746-2750) — наши тензоры называются `blk.N.ffn_{gate,up,down}_exps.weight`,
  так что `-cmoe` покрывает ровно их; `-ncmoe/--n-cpu-moe N` = эксперты только
  первых N слоёв (regex `blk\.N\.ffn_…`, common.h:1298-1312). `-ot` — та же
  механика через `std::regex_search` по имени тензора
  (src/llama-model-loader.cpp:1389-1400).
- **Тред-офф mmap vs pinned**: `-ot …=CPU` при `-lm mmap` выбирает
  `CPU_Mapped`-буфер и печатает warning «tensor overrides to CPU are used with
  mmap enabled - consider using --load-mode none for better performance»
  (loader:1395-1400). Но `--load-mode none` выключает lazy-engram (lazy требует
  mmap) и пиннит эксперты; docs/moe-cache.md:10: host-эксперты пиннятся только
  при `-lm none|mlock|dio`, **не при mmap**, и только тогда `--moe-cache-cpu-share`
  реально помогает. Наш компромисс: `-lm mmap` (нужен для PLE-lazy) и
  `--moe-cache-cpu-share 0` по умолчанию; альтернатива для Q6/Q8 (engram
  ≤ 21.76 GiB, RAM хватает) — `-lm none` + `--moe-cache-cpu-share 0.5…0.95`,
  проверить `scripts/moe-cache-tune.py`.
- Бюджет на карту при 256K (Q4_K_XL): attn ~0.77 GiB + KV ~3.25 GiB =
  **~4.0 GiB обязательного**, остаётся ~11 GiB на карту под кэш экспертов
  (минус контекст вычислений/графы ~0.5–1 GiB и минус дисплей на GPU1).
- **`--moe-cache-mib` реалистично 8000–9000** суммарно (по ~4–4.5 GiB на
  карту): 8 GiB кэша при 464 MiB/слой покрывает ~17 слоёв из 41 «горячих»
  экспертов (порядка 40 % экспертного объёма), остальное — upload с CPU.
  Unsloth-таблица (unsloth-qwen4.md:240-246) даёт на 16-ГБ карте
  `--moe-cache-mib` → 127 t/s против 70 без кэша (2×); на 24 ГБ — 131–138.
  Точное значение — `scripts/moe-cache-tune.py` (docs/moe-cache.md:19-27:
  6 запусков, 2 размера × shares 0/0.5/0.95, рекомендация — минимальный share
  в пределах 5 % от лучшего). Тюнить в бенч-тикете, не здесь.
- `--moe-cache-cpu-share F` (arg.cpp:2774): доля промахов, которые CPU считает
  сам вместо upload. Полезно, когда RAM-чтение быстрее PCIe-upload; у нас
  эксперты **mmap** (не pinned: `-lm mmap` не пиннит, docs/moe-cache.md:10),
  так что share может помочь — кандидат на тюнинг.
- **`new` (master `2ed8d0971` #33698):** «moe-cache : pipelined direct I/O
  reads of the uploaded experts» — при mmap и host-экспертах > 1.2× доступной
  RAM кэш читает их `O_DIRECT` на 8 потоков в ring из pinned-слотов (64 MiB на
  GPU), перекрывая чтение с upload (docs/moe-cache.md:12). Для Q6_K_XL
  (28.35 GiB весов + 21.76 engram > 37 GiB доступной RAM при 59 GiB total и
  занятой RAM прод-стеком) это ровно наш сценарий: **берите master ≥
  `2ed8d0971`**, не старее.

### 3.4. Engram на SSD: поведение (факт)

- `--lazy-mode on` + `-ot …=CPU`: таблица (10.99 GiB IQ4_NL / 21.76 Q8_0)
  **не резидентна**: строки читаются из файла по требованию (loader:1186-1215;
  в логе `lazy read enabled` + `enabling prefetch for
  'per_layer_token_embd.weight'`, src/llama-model.cpp:2012). Специальных
  требований к ФС нет — обычный файл + page cache; mmap-страницы вытесняемы.
- Цена: каждый gather строки (128 значений) — page fault, если строки нет в
  page cache; на NVMe (`/dev/nvme0n1p2`, 643G свободно) это доли мс, но на
  prefill 250k будет много gather'ов. Unsloth ставит engram на SSD именно
  ради экономии RAM/VRAM (> 30 %), и это штатный путь.
- `per_layer_token_embd` **не надо** класть в VRAM: 11–22 GiB не влезут.
  `--lazy-mode off` = держать резидентом (для IQ4_NL 11 GiB RAM) — вариант,
  если SSD окажется узким местом и RAM позволит.
- Вариант «`--ple` с Q8_0-таблицей» = +10.2 GiB на диске/RAM-давление, но
  лучше качество (KLD 0.0352 против 0.0375).

### 3.5. Красная линия GPU1 ≥ 512 MiB (факт + оценка)

- Текущее: дисплей на GPU1 (`display_active = Enabled`), GPU0 — без дисплея
  (`nvidia-smi --query-gpu=…,display_active`). Порог проекта — ≥ 512 MiB
  свободной VRAM на GPU1 (AGENTS.md, «Переключение движков»).
- При нашей схеме на GPU1 висят: desktop (~100–200 MiB) + половина
  attn/KV/кэша (~4 GiB обязательного + кэш). При `--moe-cache-mib 8000`
  (4 GiB на карту) и 256K: GPU1 ≈ 4.0 + 4.0 + 0.5–1.0 = 8.5–9 GiB →
  свободно ~6–7 GiB, порог с запасом. **Риск не в 512 MiB, а в OOM на
  префилле 250k** (#33871 — illegal memory access при `-fa on`, не OOM) и в
  том, что `--fit on` может сам урезать контекст; поэтому `-fit off` и явные
  `-ngl/-ts/-c`.
- Проверять при запуске: `nvidia-smi --query-gpu=memory.free …` на GPU1
  после загрузки модели, и после первого префилла 250k (пик compute-буферов).

## 4. Serve-контракт (проверено на живом CPU-инстансе того же бинаря)

Инстанс: `build/bin/llama-server` из `8e821c729`, `-ngl 0`, шард1 + `--ple`,
`-ot per_layer_token_embd=CPU`, `-c 32768`, `--jinja`.

### 4.1. `/v1/models`, `/props`, `/health`

- `GET /health` → `{"status":"ok"}` (до загрузки — 503 `{"status":"starting"}`
  по коду tools/server/server-http.cpp:59).
- `GET /v1/models` → `{"models":[…],"object":"list","data":[{"id":<путь или alias>,
  "aliases":[…],"object":"model","architecture":{"input_modalities":["text"],…}}]}`.
  **`id` = полный путь к файлу, пока не задан `-a/--alias`** (проверено);
  `capabilities":["completion"]` в `models[]` — хардкод, не признак vision.
- `GET /props` → `total_slots` (=`-np`), `model_path`, `modalities
  {"vision":false,...}` (с `--mmproj` станет `vision: true`), `bos_token`,
  `eos_token`, `build_info` = `b13035-8e821c729`, полный словарь
  `chat_template_caps` (см. 4.3), `default_generation_settings`.
- Служебные: `/slots`, `/metrics` (Prometheus), `/tokenize`, `/detokenize`,
  `/apply-template` — все в tools/server/server-http.cpp:59-64,340.

### 4.2. `/v1/chat/completions`: streaming, usage, timings

Non-stream ответ (реальный, `max_tokens:8`):

```json
{"choices":[{"finish_reason":"length","index":0,"message":{"role":"assistant",
  "content":"","reasoning_content":"The user just said \"hi\". I"}}],
 "usage":{"completion_tokens":8,"prompt_tokens":23,"total_tokens":31,
          "prompt_tokens_details":{"cached_tokens":0}},
 "timings":{"cache_n":0,"prompt_n":23,"prompt_ms":371.454,
            "prompt_per_token_ms":…,"prompt_per_second":…,
            "predicted_n":8,"predicted_ms":…,"predicted_per_token_ms":…,
            "predicted_per_second":…}}
```

- `timings` — те же ключи, что ждёт бенч-стек (prompt_n/ms/tok/s,
  predicted_n/ms/tok/s, cache_n). **Есть и в non-stream, и в стриме.**
- Стрим: SSE `data: {...}` чанки; при `stream_options.include_usage: true`
  последний чанк — `{"choices":[],"usage":{…},"timings":{…}}`, затем
  `data: [DONE]` (проверено). Без `include_usage` usage-чанка нет.
- `cache_n` работает: второй запрос с тем же префиксом дал
  `prompt_n:4, cache_n:20`.
- `finish_reason`: `stop` / `length` / `tool_calls`.

### 4.3. Reasoning (факт: `/props` + живые запросы)

- `chat_template_caps.reasoning_effort_levels = ["low","high","xhigh"]`,
  `reasoning_effort_rejected = ["minimal","medium","max"]` — это **словарь
  шаблона Qwen4** (шаблон в GGUF принимает только `xhigh|high|low|off`).
- Дефолт шаблона без параметров — **`high`** (в GGUF-шаблоне
  `{%- set effort = reasoning_effort if reasoning_effort is not none else 'high' -%}`),
  т.е. голый запрос = thinking high; в ответе `message.reasoning_content`.
- `reasoning_effort: "medium"` → **400** `reasoning_effort "medium" is not
  supported by the chat template, supported levels: low, high, xhigh`
  (server-common.cpp:1759-1764 по `reasoning_effort_rejected`).
- `reasoning_effort: "none"` → **200 без thinking** (server-common.cpp:1751-1757:
  `none`/`off` ставят `enable_thinking=false` и вычищают `reasoning_effort`,
  если его нет в списке уровней).
- `reasoning_effort: "off"` в `chat_template_kwargs` → **500** с
  `Jinja Exception: Conflicting thinking settings: enable_thinking=true with
  reasoning_effort=off` — **известный баг #33743** (сервер по умолчанию
  передаёт `enable_thinking=true` в шаблон; `inputs.enable_thinking = true` —
  server-common.h:400, а `--reasoning auto` его не сбрасывает).
  Правильный путь: top-level `reasoning_effort: "none"`, либо
  `chat_template_kwargs: {"enable_thinking": false}` (оба — 200, проверено).
- Число в `reasoning_effort` — **зависит от места** (проверено):
  top-level число (`3`) → **200, thinking с дефолтным `high`** — сервер
  читает поле как строку (`json_value(body, "reasoning_effort",
  std::string(""))`, server-common.cpp:1749) и при нестроковом типе берёт
  пустое значение → поле игнорируется; `chat_template_kwargs:
  {"reasoning_effort": 3}` или строка `"3"` → **500** `Jinja Exception:
  Unexpected reasoning effort 3. Supported efforts are xhigh, high, low and
  off.` Т.е. валидации «число — нет» как у NInfer здесь нет: мусор в kwargs
  даёт 500 (серверный), а не 400.
- Серверные флаги: `-rea/--reasoning [on|off|auto]` (arg.cpp:3773) задаёт
  **дефолт** для всех запросов (`off` = `enable_thinking=false` в
  `default_template_kwargs`); `--reasoning-effort LEVEL`
  (arg.cpp:3787) — дефолтный effort, `default` = не задавать;
  `--reasoning-format {none,deepseek,deepseek-legacy}` (arg.cpp:3761) —
  куда класть мысли (`deepseek` → `reasoning_content`, дефолт auto).
  Для llama-swap: дефолт `auto` (thinking), клиент рулит
  `reasoning_effort`/`enable_thinking`.

### 4.4. Tools и `tool_choice` (проверено живьём)

| `tool_choice` | результат |
| --- | --- |
| отсутствует / `"auto"` | 200, `finish_reason: "tool_calls"`, корректный `tool_calls[{name, arguments:"{\"city\":\"Paris\"}"}]` |
| `"required"` | 200, tool call (мин. 1 вызов — `min_calls=1` в парсере, common/parsers/qwen3-coder.cpp:118) |
| `"none"` | 200, **tool-разметка остаётся текстом** в `content` (`<tool_call>…`) — это документированное поведение (парсер выключен) |
| `{"type":"function","function":{"name":"get_time"}}` | 200, **именованный вызов реально исполняется**: при двух инструментах и вопросе «Tell me the time in Tokyo» вернулся `get_time` с `{"tz":"Asia/Tokyo"}`, хотя модель тянула к разговору (forced mode = `REQUIRED` + `allowed[name]`, common/chat.cpp:349-353) |
| `{"type":"allowed_tools","allowed_tools":{"mode":"required","tools":[…]}}` | 200, поддержано (chat.cpp:355-367), но модель может ответить текстом — режим лишь ограничивает набор |

- **Ошибка при именованном вызове:** если передать `tool_choice` строкой
  (JSON-строка вместо объекта) → 400 `Invalid tool_choice: "{...}"`
  (chat.cpp:375). Имя должно совпадать ровно с одним инструментом
  (`tool_choice function name must match exactly one supplied tool`, chat.cpp:383).
- `parallel_tool_calls` — дефолт из caps (`supports_parallel_tool_calls`),
  парсер строит `zero_or_more`/`eps` (qwen3-coder.cpp:120).
- Формат — XML `<tool_call><function=…><parameter=…>`; парсер — **Qwen3-Coder**
  (детект по `<tool_call>`+`<function=`+`<parameter=`, common/chat.cpp:1612-1619),
  с compact-think вариантом для Qwen4 (`<tool_call>` как end-of-thinking,
  qwen3-coder.cpp:33-50). Известный баг парсера при пустом параметре с
  одиночным `\n` — #33752 (см. риски).

### 4.5. Structured output, vision, ошибки

- `response_format: {"type":"json_schema","json_schema":{"schema":{…}}}` →
  **200**, валидный JSON по схеме (проверено: `{"name":"Ada Lovelace","age":36}`,
  reasoning отдельно). Работает через grammar (`json_schema_to_grammar`,
  common/chat.cpp:1877; `p.schema(...)` в парсере).
- `response_format: {"type":"json_object"}` → 200 (пустая схема = любой объект,
  server-common.cpp:1645-1647). `"text"` — без грамматики.
- `grammar` (GBNF) — отдельное поле, взаимоисключимо с `json_schema`
  (`Cannot use both json_schema and grammar`, server-common.cpp:1614).
- **tools + structured output → 400** `Cannot use response_format or json_schema
  with tools.` (server-common.cpp:1724-1726; «only a few models natively support
  response_format and tools, but none have support yet»). `grammar` с tools —
  тоже 400 (`Cannot use custom grammar constraints with tools`, :1721).
- Vision: `--mmproj mmproj-BF16.gguf` — проверено: лог
  `loaded multimodal model, '…/mmproj-BF16.gguf'`, `/props` →
  `modalities: {"vision":true,"video":true,"audio":false}`; архитектура
  `qwen4exp` сама vision-тензоров не несёт — проектор отдельный, грузится
  общим clip/mtmd-механизмом. Контент — OpenAI `image_url` (base64 или URL)
  в `content`-массиве; шаблон модели рендерит
  `<|vision_start|><|image_pad|><|vision_end|>`.
- Прочие ошибки: неизвестный `response_format.type` → 400
  `response_format type must be one of "text", "json_object" or "json_schema"`;
  `messages` не массив → 400 `Expected 'messages' to be an array`;
  assistant без content и tool_calls → 400; `enable_thinking` строкой →
  400 `invalid type for "enable_thinking" (expected boolean, got string)`.

## 5. Standalone-запуск для бенча

### 5.1. Команда, health, остановка, логи (проверено на CPU-инстансах)

```sh
# старт (порт 8082, как принято в бенч-корпусе; host только loopback)
CUDA_VISIBLE_DEVICES=0,1 /opt/llama/bin/llama-server \
  -m /opt/models/Qwen4-35B-A3B-GGUF/UD-Q4_K_XL/Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf \
  --ple /opt/models/Qwen4-35B-A3B-GGUF/engram/Qwen4-35B-A3B-engram-IQ4_NL.gguf_file \
  --mmproj /opt/models/Qwen4-35B-A3B-GGUF/mmproj-BF16.gguf \
  --load-mode mmap --lazy-mode on -ot per_layer_token_embd=CPU \
  -ngl all -sm layer -ts 1,1 -c 262144 -ctk f16 -ctv f16 -fa on \
  --spec-type draft-mtp --spec-draft-n-max 2 --moe-cache-mib 8000 \
  -fit off -np 1 -a llama-qwen4-ud-q4 \
  --host 127.0.0.1 --port 8082 --jinja > /tmp/llama-qwen4.log 2>&1 &
echo $! > /tmp/llama-qwen4.pid

# готовность: 503 {"status":"starting"} пока грузится, потом 200 {"status":"ok"}
until curl -sf http://127.0.0.1:8082/health >/dev/null; do sleep 2; done

# остановка: SIGTERM (graceful; сервер сам освобождает VRAM)
kill -TERM "$(cat /tmp/llama-qwen4.pid)"; wait

# логи: stdout/stderr (в файле выше); -lv 4 — подробно (KV-размеры, lazy, fit)
```

- `CUDA_VISIBLE_DEVICES=0,1` — карта 0 без дисплея, карта 1 дисплейная; имена
  устройств в llama.cpp идут в порядке CUDA-устройств (`-mg 0` — карта без
  дисплея, если понадобится main-gpu).
- Прогрев: `--no-warmup` выключает warmup-прогон (для чистого замера холодного
  старта); без него сервер сам делает короткий прогрев.
- Модель не выгружается между запросами (в отличие от llama-swap) — бенч
  гоняет серию запросов в один процесс; `cache_prompt` работает
  (`cache_n` в `timings`), для чистых замеров слать `"cache_prompt": false`.
  **`-np` по умолчанию = auto → 4 слота** и `kv_unified=true`: в логе
  `n_slots = 4, n_ctx_slot = 8192` при `-c 8192`, т.е. `-c` = общий пул
  (поправка к обычному чтению «на слот»); с `-np 1` пул = `-c`.
- Замер холодного старта: `time` от запуска до первого 200 `/health`;
  VRAM — `nvidia-smi --query-gpu=index,memory.used,memory.free
  --format=csv,noheader` после `/health` и после каждого префилла.

### 5.2. Переключение квантов без пересборки (факт)

Меняются **только два пути и `--moe-cache-mib`** — бинарь тот же:

| квант | `-m` (shard1) | `--ple` | эксперты/слой | рекомендация кэша |
| --- | --- | --- | --- | --- |
| UD-IQ4_XS | `UD-IQ4_XS/…-00001-of-00002.gguf` | `engram/…-IQ4_NL.gguf_file` | 416 MiB | 8000–9000 |
| UD-Q4_K_XL | `UD-Q4_K_XL/…-00001-of-00002.gguf` | `engram/…-IQ4_NL.gguf_file` | 464 MiB | 8000–9000 |
| UD-Q6_K_XL | `UD-Q6_K_XL/…-00001-of-00002.gguf` | `engram/…-Q8_0.gguf_file` | 630 MiB | 6000–8000 |
| UD-Q8_K_XL | `UD-Q8_K_XL/…-00001-of-00002.gguf` | `engram/…-Q8_0.gguf_file` | 816 MiB | 4000–6000 |

Проверено на CPU: `UD-Q6_K_XL` + `engram-Q8_0` стартует и отвечает `/health`
200 (лог `/tmp/cpu-probe4.log`). Engram можно смешивать: IQ4_NL-таблица с
Q6-квантом тоже грузится (это и есть смысл `--ple`), меняется только качество
(KLD). Контекст меняется только `-c`; KV-тип — `-ctk/-ctv`.
`--moe-cache-mib` задаётся в MiB **суммарно** (делится по `-ts`).

### 5.3. Что мерить в бенч-тикетах (по протоколу карты)

- prefill 40k/150k/250k: `timings.prompt_per_second` + TTFT; **обязательно
  `-fa on` и `-fa off`** (см. #33871) и `cache_prompt: false`.
- decode: `timings.predicted_per_second`, `predicted_n`; сравнить
  `--spec-type` off / `--spec-draft-n-max 1` / `2` (см. #33673 — depth ≥ 2
  нестабилен).
- параллельный decode: `-np 2` + `--parallel 2` запроса; но #33673/#33871
  делают многослотовый режим рискованным — для первого прогона `-np 1`.
- VRAM пик: `nvidia-smi` до/после загрузки и после префилла 250k;
  RAM/page-locked: `/proc/<pid>/status` (VmRSS, VmLck), `smaps_rollup`.
- quality smoke: tool call (auto/named), json_schema, vision (одна картинка),
  thinking не обрывается, CJK-промпт не пустой.

## 6. Риски: известные баги qwen4exp и что проверять

### 6.1. Открытые баги, релевантные нашим замерам (GitHub, 2026-12-06)

- **#33673 (open) — CUDA illegal memory access при `--spec-draft-n-max ≥ 2`**
  (MTP replay path). Воспроизведено на 3 картах, `--parallel 2`, `UD-Q4_K_XL`,
  f16 KV, `-fa on`: 6/6 крашей при depth ≥ 2, 0 при depth 1 / `--spec-type
  none` / без CUDA graphs / `-np 1` (у второго репортёра — и на `-np 1`
  с длинной генерацией). Механизм: `n_rs_seq = draft.n_max`, `rs_replay`
  включён для `LLM_ARCH_QWEN4EXP`, и qwen4exp — единственная архитектура в
  этом списке с PLE conv state (`cache_ple_r`, `n_pend = n_rs_seq + 1`).
  → **Для бенча MTP: начинать с depth 1** (acceptance ~0.89 против 0.68 на 2)
  или без MTP; depth 2 — только как отдельный замер с ожиданием краша.
- **#33871 (open) — illegal memory access на ~20k prefill при `-fa on`**
  (`ggml_backend_cuda_synchronize`). `-fa off` — 8/8 чисто на 10k–60k.
  Триаж: на Linux `sm_89`/`4f96610` `compute-sanitizer` не нашёл ошибок,
  но воспроизвели на Linux `sm_89`+`sm_86` (`2ed8d0971`) и fault в
  `flash_attn_ext_f16<DKQ=256,DV=256,…>`; предложенный фикс tile dispatch
  снимает крэш, но «not free» по скорости и не смёржен.
  → **Наш ключевой риск**: Qwen4 QSA имеет `DKQ=DV=256` — ровно этот
  инстанс. Первый прогон 150k/250k — с `-fa off` как контроль; `-fa on` —
  отдельным прогоном, и при крэше фиксируем как блокер скорости.
- **#33743 (open) — `reasoning_effort: "off"` в `chat_template_kwargs` → 500**
  (подтверждено у нас); обход — top-level `reasoning_effort: "none"` или
  `enable_thinking: false`. PR в работе (ankitgala007, 2026-12-04).
- **#33752 (open) — tool-парсер съедает следующий параметр, если значение
  пустое с одиночным `\n`** (`<parameter=query>\n</parameter>`): аргументы
  склеиваются в один. Проявляется ~1/10 на seed'ах; обход — не давать
  пустых значений / повторить. Бенч-tool-smoke должен проверять именно
  пустые строковые аргументы.
- **#33751 (open) — greedy-выход зависит от разбиения промпта на батчи**
  (`-ub`, chat-checkpoint split): `/v1/chat/completions` ≠ `/completion` при
  одинаковом промпте; с `--skip-chat-parsing` совпадает. На `-ub 4`
  наблюдается деградация (смешение языков, Fraktur). На не-GDN модели
  расходятся только near-tie токены (обычная численная чувствительность).
  → **Фиксировать `-ub`/`-b` в замерах** и не сравнивать прогоны с разными
  `-ub`; для воспроизводимости `-ub 512 -b 2048` (дефолты) и `temperature 0`.
- **#33826 (open, feature request) — нет NVFP4/NVFP4-KV**: Qwen4-экосистема
  рекомендует NVFP4 KV, llama.cpp его не умеет; FP8 для qwen4exp запрещён
  (llama-context.cpp:4551). → только f16/bf16/q8_0/q4_0 KV.
- **#28933 (closed)** — рост host-RSS/swap при обычном чате на 128 GB unified
  (qwen4_exp, 2026-09-15). Закрыт, но при engram-lazy в mmap стоит мерить
  RSS (наш сценарий — 59 GiB RAM).
- **#33764/#33843 (open, convert)** — конверсия Intel AutoRound/FP8 и LoRA
  для qwen4exp: нас не касается (мы не конвертируем).
- **#33882/#33862/#33763/#33789** — Vulkan/gfx1152/gfx1151/Windows-китайский
  промпт: не наш бэкенд, но #33789 («crashes silently on longer Chinese
  prompt», Windows) напоминает о проверке CJK на нашем стеке.

### 6.2. Что проверить в бенч-тикетах (чек-лист)

1. **MTP**: depth off / 1 / 2 × (thinking on/off), 2000+ токенов генерации,
   3 повтора; ловить `illegal memory access` в логе. Ожидание: depth 2 может
   упасть (#33673) → фиксировать как «MTP depth 2 нестабилен на этом билде».
2. **-fa on/off на 150k/250k**: если `on` падает — замеры prefill только с
   `off` (медленнее) и явная пометка в Answer; сравнить с strata/basalt.
3. **Длинный контекст**: 250k prefill + decode 512; проверить обрыв
   thinking на 200k+ и повторяемость (greedy) при фиксированных `-ub/-b`.
4. **CJK/thinking**: промпт на китайском 4–8k, thinking on; ответ не пустой,
   не «////»-спам (симптом #33862).
5. **Tool calls**: auto / required / named на двух инструментах; пустой
   строковый аргумент (ловушка #33752); tools+json_schema → 400 (ожидаемо).
6. **Reasoning**: `none`, `enable_thinking:false`, `low/high/xhigh`,
   `off` (ожидаемо 500 — задокументировать), `medium` (400).
7. **Vision**: одна картинка + текст, `--mmproj`; ответ по картинке, не пустой.
8. **VRAM/RAM**: пики на GPU0/GPU1 после 250k prefill; порог GPU1 ≥ 512 MiB;
   RSS процесса и page cache (engram lazy); своп не растёт.

## Вывод (ответ одной строкой)

**Собирается**: `cmake -DGGML_CUDA=ON -DCMAKE_CUDA_ARCHITECTURES=120
-DLLAMA_BUILD_UI=OFF -DLLAMA_CURL=OFF -DCMAKE_EXE_LINKER_FLAGS=-Wl,--allow-shlib-undefined`
из `nvidia/cuda:13.0.0-devel-ubuntu24.04` на коммите
`8e821c7292c94a291e9b8e8ae4b4bf0debcb0e5b` (b13033-2, 2026-12-06); CUDA 13.3
runtime уже в образе, `120→120a`, рантайм-зависимости (libssl3/libgomp/
libzstd) уже стоят, бинарь+libs ≈ 117 MiB. **Запускается** командой из 2.3
(`--ple` engram-файлом, lazy+mmap, `-ot per_layer_token_embd=CPU`,
`-sm layer`, f16 KV, `--moe-cache-mib ~8000`); **256K — да** по KV
(6.25 GiB f16, измерено), но **эксперты в VRAM не влезают** ни в одном
кванте — рабочий режим «эксперты в RAM/SSD + кэш», обе карты нужны под
attn/KV/кэш. Главные риски — **MTP depth ≥ 2 (#33673)** и **`-fa on` на
≥ 20k prefill (#33871)**; обходить: depth 1, `-fa off` как контроль,
top-level `reasoning_effort: "none"` вместо `off` (#33743).

## Источники

- Клон `../llama.cpp`: `origin/master` = `8e821c7292c94a291e9b8e8ae4b4bf0debcb0e5b`
  (`b13033-2-g8e821c729`, 2026-12-06 18:30 +0100); коммиты `74e7f4465` (#33626),
  `2ed8d0971` (#33698), `a105b1924` (#33702), `0a069810e` (#33778),
  `db7654fe6` (#33786), `7dca4a8da` (#33380).
- Живая сборка: `/tmp/llamacpp-build/build/bin/llama-server` (Release, gcc 15.2,
  CUDA 13.3.73, CMake 4.5.1) и `/tmp/llama-src13/build2/bin/llama-server`
  (nvidia/cuda:13.0.0-devel-ubuntu24.04, CMake 3.28.3, gcc 13.3, CUDA 13.0.48,
  `libggml-cuda.so` 90 130 896 B). Логи: `/tmp/llamacpp-build.log`,
  `/tmp/build13.log`, `/tmp/build13b.log`.
- Код: common/arg.cpp (2678, 2697, 2741, 2764, 2797, 2815, 3019, 3035-3052,
  311, 2433, 2451, 2565, 3339, 3355, 3754, 3761, 3773, 3787, 4223, 4357),
  common/speculative.cpp:76, 1925-2060, 3239-3285; common/chat.cpp:339-395,
  1612-1619, 1662-1810; common/parsers/qwen3-coder.cpp:3-130;
  common/common.h:400, 484, 505-510, 613; common/common.cpp:1240-1272, 1727;
  common/fit.cpp:221-225, 550-576, 980-1008; src/llama-model-loader.cpp:590-760,
  1186-1215; src/llama-model.cpp:384, 1884-1889, 2012-2015, 3440-3500, 4285-4295;
  src/llama-context.cpp:4551-4563; src/models/qwen4exp.cpp:55-80, 182-240;
  src/llama-memory-hybrid-idx.cpp:50-72; docs/models.md:38-46; docs/moe-cache.md;
  ggml/src/ggml-cuda/CMakeLists.txt:44-98; ggml/CMakeLists.txt:200, 297;
  tools/server/server-common.cpp:1594-1770, 1817-1822; server-http.cpp:59-64,340;
  server-context.cpp:1520-1531, 5671-5687.
- CI: .github/workflows/build-cuda-ubuntu.yml:30-75, release.yml:340-354,
  docker.yml:107-108, ci-self-hosted-cuda.yml:53.
- GitHub issues/PR (2026-12-06): #33626 (merged), #31185 (--ple), #33673,
  #33871, #33743, #33752, #33751, #33826, #28933, #33764, #33843, #33882,
  #33862, #33763, #33789, #33695, #32044, #29286.
- HF: `unsloth/Qwen4-35B-A3B-GGUF` API tree (размеры), README.md,
  engram/README.md, engram/set_split.py; заголовки GGUF на диске
  (`/opt/models/Qwen4-35B-A3B-GGUF/…`: shard1 20.5/24.7/30.5/40.5 ГБ,
  engram IQ4_NL 11 520 258 240 B, Q8_0 21 760 487 616 B, mmproj-BF16
  902 822 144 B).
- unsloth-док `https://unsloth.ai/docs/models/qwen4` (2026-12-06): требования,
  `--moe-cache-mib` (127 t/s на 16 ГБ), MTP depth 2 (1.3×), `--ple`-обмен
  engram, sampling-пресеты.
- Наш `router/Dockerfile` (стадия strata-build, CUDA 13.3 libs), AGENTS.md
  (красная линия GPU1, house style `LD_LIBRARY_PATH`), `/opt/models` stat,
  `nvidia-smi` (2× RTX 5070 Ti, display_active GPU1, 59 GiB RAM).