# Единый образ-оркестратор: llama-swap v265 + движки-дети (NInfer TP=2
# v0.16.11 из capy-flash, basalt v0.8.0 для Qwen4, Strata 0.2.28). llama.cpp и
# Strata 0.1.45 из образа убраны (ADR-0012): Qwen3.8 strata-ID удалены,
# Qwen4 идёт basalt/strata.
#
# База — ubuntu:26.04: готовые бинарники capy-flash (бывший ninfer-tp2) собраны
# под glibc 2.42 / FFmpeg 8 (libavcodec62). CUDA 13.3 runtime-библиотеки
# (libcudart/libcublas .so.13, на которые линкуются все движки) копируются из
# запиненного образа ghcr.io/ggml-org/llama.cpp:server-cuda13-b10438
# (Ubuntu 24.04 + CUDA 13.3). llama-swap — запиненный релиз v265.
#
# Движки запускаются llama-swap как дочерние процессы через `cmd` в config.d/.
# docker.sock не используется. LD_LIBRARY_PATH задаётся пер-модельным `env:`
# (у NInfer `/opt/ninfer/lib` обязан быть первым: своего RPATH у бинарника
# нет; у basalt и Strata CUDA-библиотеки — из /usr/local/cuda-13.3/lib64),
# поэтому глобальный ENV здесь не выставляется.
#
# Сборка: docker compose build  (сервис llama-swap без профиля, см.
# docker-compose.yaml). Обновление движка = новый тег образа + новые build-args.
#
# Strata 0.2.28 собирается на стадии strata-build из дерева 0.2.28
# (additional context strata-src = /opt/strata-0.2.28): upstream-раскладка
# сдвинулась в engine/ + terminal/ (0.2.16). basalt собирается на стадии
# basalt-build из релизного тега v0.8.0. В образ идут только
# бинарники + serve/tools/venv; веса — маунты compose (RO /opt/models).

# ------------------------------------------------------------------ basalt
# Стадия basalt: devel-образ с nvcc (та же база, что у Strata). Пин — тег
# v0.8.0: поддержка нового NVFP4-пака Qwen4, peer/nvfp4 KV, DFlash 2
# и vision (динамический энкодер в движке + sidecar basalt-vision).
FROM nvidia/cuda:13.0.0-devel-ubuntu24.04 AS basalt-build
ARG BASALT_GIT_REF=v0.8.0
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential ca-certificates cmake ninja-build git python3 python3-venv \
    && rm -rf /var/lib/apt/lists/*
RUN git clone --filter=blob:none --depth 1 --branch ${BASALT_GIT_REF} \
        https://github.com/jesdga95/basalt /opt/basalt-src \
    && test "$(git -C /opt/basalt-src describe --tags --exact-match HEAD)" = "${BASALT_GIT_REF}" \
    && cmake -G Ninja -S /opt/basalt-src -B /opt/basalt-src/build \
         -DCMAKE_BUILD_TYPE=Release -DBASALT_MODELS=qwen4exp \
         -DBASALT_PYTHON_ENV=OFF \
         -DCMAKE_CUDA_ARCHITECTURES=120 \
    && cmake --build /opt/basalt-src/build -j"$(nproc)"

# ------------------------------------------------------------------ Strata 0.2.28
# Стадия сборки Strata: devel-образ с nvcc. Движок собирается под CUDA 13.0 и
# работает с рантайм-библиотеками CUDA 13.3 (same-major soname .so.13).
FROM nvidia/cuda:13.0.0-devel-ubuntu24.04 AS strata-build
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential ca-certificates cmake ninja-build python3 python3-pip \
        python3-venv libatomic1 \
    && rm -rf /var/lib/apt/lists/*
# Раскладка 0.2.28: engine/ (движок), terminal/ (setup.py, serve/, tools/,
# strata_control/, data/). tests/ и bench/micro/ нужны configure-стадии
# (quant_bench собирается безусловно).
COPY --from=strata-src engine/ /src/engine/
COPY --from=strata-src terminal/setup.py terminal/requirements.txt terminal/requirements-build.txt /src/terminal/
COPY --from=strata-src terminal/serve/ /src/terminal/serve/
COPY --from=strata-src terminal/tools/ /src/terminal/tools/
COPY --from=strata-src terminal/strata_control/ /src/terminal/strata_control/
COPY --from=strata-src terminal/data/ /src/terminal/data/
WORKDIR /src/terminal
RUN python3 -m venv /opt/strata2-venv \
    && /opt/strata2-venv/bin/pip install --no-cache-dir --upgrade pip \
    && /opt/strata2-venv/bin/pip install --no-cache-dir \
         -r requirements.txt -r requirements-build.txt
ARG CUDA_ARCHITECTURES=120
# 1) strata flash_next (прод-движок Qwen4 GGUF — q4_lite geometry ниже;
#    flash_next собирается как страховка для отката на старые паки)
RUN /opt/strata2-venv/bin/cmake -G Ninja -S /src/engine -B /src/build-fn \
      -DCMAKE_BUILD_TYPE=Release -DSTRATA_ENABLE_CUDA=ON \
      -DSTRATA_BUILD_TESTS=OFF -DSTRATA_Q6K_EXPERTS=ON \
      -DSTRATA_BUILD_INKLING=OFF \
      -DCMAKE_CUDA_ARCHITECTURES=${CUDA_ARCHITECTURES} \
    && /opt/strata2-venv/bin/cmake --build /src/build-fn --target strata -j"$(nproc)"
# 2) strata q4_lite (GGUF-путь Qwen4, две карты с --layer-split auto)
RUN /opt/strata2-venv/bin/cmake -G Ninja -S /src/engine -B /src/build-q4 \
      -DCMAKE_BUILD_TYPE=Release -DSTRATA_ENABLE_CUDA=ON \
      -DSTRATA_BUILD_TESTS=OFF -DSTRATA_GEOMETRY=q4_lite \
      -DSTRATA_BUILD_INKLING=OFF \
      -DCMAKE_CUDA_ARCHITECTURES=${CUDA_ARCHITECTURES} \
    && /opt/strata2-venv/bin/cmake --build /src/build-q4 --target strata -j"$(nproc)"
# 3) strata-q4-lite (.strata-паки; в прод не идут, но бинарь в образе —
#    задел на будущие паки и диагностика)
RUN /opt/strata2-venv/bin/cmake -G Ninja -S /src/engine/src/q4lite -B /src/build-q4lite \
      -DCMAKE_BUILD_TYPE=Release -DQ4LITE_CUDA_ARCH=${CUDA_ARCHITECTURES} \
      -DQ4LITE_VENDORED_ZSTD=ON \
    && /opt/strata2-venv/bin/cmake --build /src/build-q4lite --target strata-q4-lite -j"$(nproc)"
# 4) strata-vision (CPU-энкодер; Qwen4 GGUF vision)
RUN /opt/strata2-venv/bin/cmake -G Ninja -S /src/terminal/tools/vision -B /src/build-vision \
      -DCMAKE_BUILD_TYPE=Release -DSTRATA_VISION_CUDA=OFF -DSTRATA_PORTABLE=OFF \
    && /opt/strata2-venv/bin/cmake --build /src/build-vision --target strata-vision -j"$(nproc)"

FROM ubuntu:26.04

# ca-certificates/curl — healthcheck и скачивание тарболов; libssl3t64 и
# libgomp1 — зависимости движков/llama-swap; libav*62 — FFmpeg 8 для
# видео-входа ninfer-serve; libcurl4t64 — HTTP-клиент.
RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        libssl3t64 \
        libgomp1 \
        libatomic1 \
        libavcodec62 \
        libavformat62 \
        libavutil60 \
        libswscale9 \
        libcurl4t64 \
        python3 \
        python3-pip \
        python3-venv \
    && rm -rf /var/lib/apt/lists/*

# CUDA 13.3 runtime-библиотеки (ADR-0009): из ggml-образа идёт только
# /usr/local/cuda-13.3/lib64 (digest-пин не менялся). Движки линкуются на
# libcudart/libcublas/libcublasLt .so.13.
RUN mkdir -p /app
COPY --from=ghcr.io/ggml-org/llama.cpp:server-cuda13-b10438@sha256:bb81f3e4ef93697f025156849e55b8d6a92ef10b7cae3460bf0cf8a4d6ea6283 /usr/local/cuda-13.3/lib64 /usr/local/cuda-13.3/lib64

# llama-swap v265: релизный бинарник (member llama-swap), проверяется по SHA-256.
ARG LLAMA_SWAP_VERSION=v265
ARG LLAMA_SWAP_ASSET=llama-swap_265_linux_amd64.tar.gz
ARG LLAMA_SWAP_SHA256=cb1f9a94be05afa129d3c17868f1dd2ca710b919333c7b868239dc31575dcfa1

RUN curl -fsSL -o /tmp/llama-swap.tar.gz \
        "https://github.com/mostlygeek/llama-swap/releases/download/${LLAMA_SWAP_VERSION}/${LLAMA_SWAP_ASSET}" \
    && echo "${LLAMA_SWAP_SHA256}  /tmp/llama-swap.tar.gz" | sha256sum -c - \
    && tar -xzf /tmp/llama-swap.tar.gz -C /app llama-swap \
    && chmod +x /app/llama-swap \
    && rm -f /tmp/llama-swap.tar.gz

# NInfer TP=2 v0.16.11 — последний релиз capy-flash (бывший ninfer-tp2).
# Ассет — ubuntu26.04/sm120a; SHA-256 из .sha256 релиза.
ARG NINFER_VERSION=v0.16.11
ARG NINFER_ASSET=capy-flash-v0.16.11-linux-x86_64-sm120a-ubuntu26.04.tar.gz
ARG NINFER_SHA256=966cadf0786cfee4e6c37b3cee0af1f10044804fe14309618e99743483ca6596

RUN curl -fsSL -o /tmp/ninfer.tar.gz \
        "https://github.com/ValerioDolci/capy-flash/releases/download/${NINFER_VERSION}/${NINFER_ASSET}" \
    && echo "${NINFER_SHA256}  /tmp/ninfer.tar.gz" | sha256sum -c - \
    && mkdir -p /opt/ninfer \
    && tar -xzf /tmp/ninfer.tar.gz --strip-components=1 -C /opt/ninfer \
    && cd /opt/ninfer \
    && sha256sum -c SHA256SUMS \
    && rm -f /tmp/ninfer.tar.gz

# Чат-шаблон Qwen 3.8 v22.5 вместо родного qwen3_8.jinja из тарбола:
# дефолт medium вместо xhigh, починка empty-think и tool-истории. Источник,
# хэш и мотивация — router/ninfer/README.md и docs/research/0018.
COPY ninfer/qwen38-fixed-v22.5.jinja /opt/ninfer/chat_templates/qwen3_8_fixed_v22.5.jinja

# basalt: дерево целиком (бинарник ищет install root = каталог над собой —
# data/profiles для экспертного профиля qwen4exp-40x256, .venv для serve,
# sidecar basalt-vision рядом в bin/). pyproject.toml и uv.lock нужны
# serve.doctor (проверка версий пакетов перед стартом); зависимости из
# pyproject.toml ставятся в venv системного python3 образа.
COPY --from=basalt-build /opt/basalt-src/bin /opt/basalt/bin
COPY --from=basalt-build /opt/basalt-src/data /opt/basalt/data
COPY --from=basalt-build /opt/basalt-src/serve /opt/basalt/serve
COPY --from=basalt-build /opt/basalt-src/tools /opt/basalt/tools
COPY --from=basalt-build /opt/basalt-src/pyproject.toml /opt/basalt/pyproject.toml
COPY --from=basalt-build /opt/basalt-src/uv.lock /opt/basalt/uv.lock
RUN python3 -m venv /opt/basalt/.venv \
    && /opt/basalt/.venv/bin/pip install --no-cache-dir --upgrade pip \
    && python3 -c "import tomllib; print('\n'.join(tomllib.load(open('/opt/basalt/pyproject.toml','rb'))['project']['dependencies']))" \
         > /tmp/basalt-requirements.txt \
    && /opt/basalt/.venv/bin/pip install --no-cache-dir -r /tmp/basalt-requirements.txt \
    && rm -f /tmp/basalt-requirements.txt

# Strata 0.2.28: движки + serve + control + data + venv. Рядом с basalt;
# старые strata-ID и Strata 0.1.45 из образа удалены (ADR-0012).
COPY --from=strata-build /src/build-fn/strata /opt/strata/engine/strata
COPY --from=strata-build /src/build-q4/strata /opt/strata/engine/strata-q4
COPY --from=strata-build /src/build-q4lite/strata-q4-lite /opt/strata/engine/
COPY --from=strata-build /src/build-vision/bin/strata-vision /opt/strata/engine/
COPY --from=strata-build /src/terminal/serve /opt/strata/serve
COPY --from=strata-build /src/terminal/tools /opt/strata/tools
COPY --from=strata-build /src/terminal/strata_control /opt/strata/strata_control
COPY --from=strata-build /src/terminal/data /opt/strata/data
COPY --from=strata-build /src/terminal/requirements.txt /opt/strata/requirements.txt
# HF-набор токенайзера Qwen4 и нейтральный профиль экспертов 40x256: первый
# приходит build-контекстом qwen4-tokenizer, второй генерируется в venv.
COPY --from=qwen4-tokenizer . /tmp/qwen4-tokenizer
RUN python3 -m venv /opt/strata/.venv \
    && /opt/strata/.venv/bin/pip install --no-cache-dir --upgrade pip \
    && /opt/strata/.venv/bin/pip install --no-cache-dir -r /opt/strata/requirements.txt \
    && /opt/strata/.venv/bin/python -c \
       "import sys; sys.path.insert(0,'/opt/strata/tools'); \
        from strata_tokenizer import extract_hf; \
        extract_hf('/tmp/qwen4-tokenizer', '/opt/strata/tokenizers/qwen4')" \
    && /opt/strata/.venv/bin/python -c \
       "import sys; sys.path.insert(0,'/opt/strata'); \
        from strata_control import qwen4_family; \
        qwen4_family.write_uniform_profile('/opt/strata/data/expert-profile-40x256.bin')" \
    && rm -rf /tmp/qwen4-tokenizer

WORKDIR /app

EXPOSE 8080

# Прогрев NInfer на старте — до минуты, поэтому большой start-period.
HEALTHCHECK --interval=5s --timeout=5s --start-period=900s --retries=60 \
    CMD curl -f http://localhost:8080/ || exit 1

ENTRYPOINT ["/app/llama-swap", "-config", "/app/config.yaml", "-config-dir", "/app/config.d"]