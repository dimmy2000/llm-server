# Единый образ-оркестратор: llama-swap v265 + basalt v0.8.0 (Qwen4-35B-A3B
# NVFP4, peer на двух картах). Единственный движок-ребёнок — basalt; NInfer и
# Strata выведены из прода и из образа (ADR-0014), их стадии сборки,
# бинарники и ассеты удалены. llama-swap — запиненный релиз v265.
#
# База — ubuntu:26.04: CUDA 13.3 runtime-библиотеки (libcudart/libcublas
# .so.13, на которые линкуется basalt) копируются из запиненного образа
# ghcr.io/ggml-org/llama.cpp:server-cuda13-b10438 (Ubuntu 24.04 + CUDA 13.3).
#
# Движок запускается llama-swap как дочерний процесс через `cmd` в config.d/;
# docker.sock не используется. LD_LIBRARY_PATH задаётся пер-модельным `env:`
# (`/usr/local/cuda-13.3/lib64`), поэтому глобальный ENV здесь не выставляется.
#
# Сборка: docker compose build  (сервис llama-swap без профиля, см.
# docker-compose.yaml). Обновление движка = новый тег образа + новые build-args.
#
# basalt собирается на стадии basalt-build из релизного тега v0.8.0. В образ
# идут только бинарники + serve/tools/venv; веса — маунты compose (RO /opt/models).

# ------------------------------------------------------------------ basalt
# Стадия basalt: devel-образ с nvcc. Пин — тег v0.8.0: поддержка нового
# NVFP4-пака Qwen4, peer/nvfp4 KV, DFlash 2 и vision (динамический энкодер в
# движке + sidecar basalt-vision).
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

FROM ubuntu:26.04

# ca-certificates/curl — healthcheck и скачивание тарбола llama-swap;
# libssl3t64 и libgomp1 — зависимости llama-swap/basalt; libav*62 — FFmpeg 8:
# sidecar basalt-vision ищет эти библиотеки в рантайме для видео-входа;
# libcurl4t64 — HTTP-клиент; python3-venv — окружение serve basalt.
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
        python3-venv \
    && rm -rf /var/lib/apt/lists/*

# CUDA 13.3 runtime-библиотеки: из ggml-образа идёт только
# /usr/local/cuda-13.3/lib64 (digest-пин не менялся). basalt линкуется на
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

WORKDIR /app

EXPOSE 8080

# Прелоад basalt на старте занимает 7–16 c; большой start-period покрывает
# холодную загрузку весов до первого health-ответа.
HEALTHCHECK --interval=5s --timeout=5s --start-period=900s --retries=60 \
    CMD curl -f http://localhost:8080/ || exit 1

ENTRYPOINT ["/app/llama-swap", "-config", "/app/config.yaml", "-config-dir", "/app/config.d"]