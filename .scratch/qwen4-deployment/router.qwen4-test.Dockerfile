# Тестовый образ карты qwen4-deployment (тикет 04): basalt, Strata 0.2.28
# и llama.cpp с поддержкой Qwen4-35B-A3B, поверх текущего прод-образа
# (runtime ubuntu:26.04 + CUDA 13.3 + FFmpeg 8 + NInfer/Strata 0.1.45).
#
# Собирать НЕ под прод-тег:
#   docker build -f .scratch/qwen4-deployment/router.qwen4-test.Dockerfile \
#     -t llm-server/router:qwen4-test-20261206 router
# (контекст — router/, additional context strata-src=/tmp/strata-src).
#
# Пины (2026-12-06):
#   basalt   main a942f4483074 (>= 97c1041, фикс #1540)
#   Strata   v0.2.28 = e654c31512de7dce66cd767c210ffb28d8e26fb9 (движок 0.1.75.0)
#   llama.cpp master 8e821c7292c94a291e9b8e8ae4b4bf0debcb0e5b (b13033-2)
#
# Раскладка:
#   /opt/basalt/{bin,data,serve,tools,.venv}
#   /opt/strata-0.2.28/{engine,serve,tools,strata_control,data,.venv,tokenizers/qwen4}
#   /opt/llama/bin/{llama-server,lib*.so*}
#
# Тег пишется в Answer тикета 04; прод-тег и compose не меняются.

ARG CUDA_DEVEL=nvidia/cuda:13.0.0-devel-ubuntu24.04
ARG RUNTIME_BASE=llm-server/router:v265-capy0.16.11-strata1

# ---------------------------------------------------------------- basalt
FROM ${CUDA_DEVEL} AS basalt-build
ARG BASALT_GIT_REF=a942f4483074
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential ca-certificates cmake ninja-build git python3 python3-venv \
    && rm -rf /var/lib/apt/lists/*
RUN git clone --filter=blob:none https://github.com/jesdga95/basalt /opt/basalt-src \
    && git -C /opt/basalt-src checkout --detach ${BASALT_GIT_REF} \
    && cmake -G Ninja -S /opt/basalt-src -B /opt/basalt-src/build \
         -DCMAKE_BUILD_TYPE=Release -DBASALT_MODELS=qwen4exp \
         -DCMAKE_CUDA_ARCHITECTURES=120 \
    && cmake --build /opt/basalt-src/build -j"$(nproc)"

# ---------------------------------------------------------------- Strata 0.2.28
FROM ${CUDA_DEVEL} AS strata-build
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential ca-certificates cmake ninja-build python3 python3-venv \
        libatomic1 \
    && rm -rf /var/lib/apt/lists/*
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
# 1) strata flash_next (старые strata-ID; собирается для полноты образа)
RUN /opt/strata2-venv/bin/cmake -G Ninja -S /src/engine -B /src/build-fn \
      -DCMAKE_BUILD_TYPE=Release -DSTRATA_ENABLE_CUDA=ON \
      -DSTRATA_BUILD_TESTS=OFF -DSTRATA_Q6K_EXPERTS=ON \
      -DSTRATA_BUILD_INKLING=OFF \
      -DCMAKE_CUDA_ARCHITECTURES=${CUDA_ARCHITECTURES} \
    && /opt/strata2-venv/bin/cmake --build /src/build-fn --target strata -j"$(nproc)"
# 2) strata q4_lite (GGUF-путь Qwen4)
RUN /opt/strata2-venv/bin/cmake -G Ninja -S /src/engine -B /src/build-q4 \
      -DCMAKE_BUILD_TYPE=Release -DSTRATA_ENABLE_CUDA=ON \
      -DSTRATA_BUILD_TESTS=OFF -DSTRATA_GEOMETRY=q4_lite \
      -DSTRATA_BUILD_INKLING=OFF \
      -DCMAKE_CUDA_ARCHITECTURES=${CUDA_ARCHITECTURES} \
    && /opt/strata2-venv/bin/cmake --build /src/build-q4 --target strata -j"$(nproc)"
# 3) strata-q4-lite (.strata-паки) — отдельный проект
RUN /opt/strata2-venv/bin/cmake -G Ninja -S /src/engine/src/q4lite -B /src/build-q4lite \
      -DCMAKE_BUILD_TYPE=Release -DQ4LITE_CUDA_ARCH=${CUDA_ARCHITECTURES} \
      -DQ4LITE_VENDORED_ZSTD=ON \
    && /opt/strata2-venv/bin/cmake --build /src/build-q4lite --target strata-q4-lite -j"$(nproc)"
# 4) strata-vision (CPU-энкодер, как в проде)
RUN /opt/strata2-venv/bin/cmake -G Ninja -S /src/terminal/tools/vision -B /src/build-vision \
      -DCMAKE_BUILD_TYPE=Release -DSTRATA_VISION_CUDA=OFF -DSTRATA_PORTABLE=OFF \
    && /opt/strata2-venv/bin/cmake --build /src/build-vision --target strata-vision -j"$(nproc)"

# ---------------------------------------------------------------- llama.cpp
FROM ${CUDA_DEVEL} AS llamacpp-build
ARG LLAMACPP_GIT_REF=8e821c7292c94a291e9b8e8ae4b4bf0debcb0e5b
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential ca-certificates cmake ninja-build git libssl-dev \
    && rm -rf /var/lib/apt/lists/*
RUN git clone --filter=blob:none https://github.com/ggml-org/llama.cpp /opt/llama-src \
    && git -C /opt/llama-src checkout --detach ${LLAMACPP_GIT_REF} \
    && cmake -G Ninja -S /opt/llama-src -B /opt/llama-src/build \
         -DCMAKE_BUILD_TYPE=Release -DGGML_CUDA=ON \
         -DCMAKE_CUDA_ARCHITECTURES=120 -DGGML_CUDA_NCCL=OFF \
         -DCMAKE_EXE_LINKER_FLAGS=-Wl,--allow-shlib-undefined \
         -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF \
         -DLLAMA_BUILD_UI=OFF -DLLAMA_CURL=OFF \
    && cmake --build /opt/llama-src/build -j"$(nproc)" --target llama-server

# ---------------------------------------------------------------- runtime
FROM ${RUNTIME_BASE}

# basalt: дерево целиком (бинарник ищет install root = каталог над собой).
COPY --from=basalt-build /opt/basalt-src/bin /opt/basalt/bin
COPY --from=basalt-build /opt/basalt-src/data /opt/basalt/data
COPY --from=basalt-build /opt/basalt-src/serve /opt/basalt/serve
COPY --from=basalt-build /opt/basalt-src/tools /opt/basalt/tools
COPY --from=basalt-build /opt/basalt-src/requirements.txt /opt/basalt/requirements.txt
RUN python3 -m venv /opt/basalt/.venv \
    && /opt/basalt/.venv/bin/pip install --no-cache-dir --upgrade pip \
    && /opt/basalt/.venv/bin/pip install --no-cache-dir -r /opt/basalt/requirements.txt

# Strata 0.2.28: движки + serve + control + data + venv (рядом с прод-деревом
# /opt/strata 0.1.45, которое остаётся нетронутым).
COPY --from=strata-build /src/build-fn/strata /opt/strata-0.2.28/engine/strata
COPY --from=strata-build /src/build-q4/strata /opt/strata-0.2.28/engine/strata-q4
COPY --from=strata-build /src/build-q4lite/strata-q4-lite /opt/strata-0.2.28/engine/
COPY --from=strata-build /src/build-vision/bin/strata-vision /opt/strata-0.2.28/engine/
COPY --from=strata-build /src/terminal/serve /opt/strata-0.2.28/serve
COPY --from=strata-build /src/terminal/tools /opt/strata-0.2.28/tools
COPY --from=strata-build /src/terminal/strata_control /opt/strata-0.2.28/strata_control
COPY --from=strata-build /src/terminal/data /opt/strata-0.2.28/data
COPY --from=strata-build /src/terminal/requirements.txt /opt/strata-0.2.28/requirements.txt
# HF-набор токенайзера Qwen4 — из build-context (он в /opt/models на хосте, но
# образ его не видит на build-стадии; каталог маленький).
COPY --from=qwen4-tokenizer . /tmp/qwen4-tokenizer
RUN python3 -m venv /opt/strata-0.2.28/.venv \
    && /opt/strata-0.2.28/.venv/bin/pip install --no-cache-dir --upgrade pip \
    && /opt/strata-0.2.28/.venv/bin/pip install --no-cache-dir -r /opt/strata-0.2.28/requirements.txt \
    && /opt/strata-0.2.28/.venv/bin/python -c \
       "import sys; sys.path.insert(0,'/opt/strata-0.2.28/tools'); \
        from strata_tokenizer import extract_hf; \
        extract_hf('/tmp/qwen4-tokenizer', '/opt/strata-0.2.28/tokenizers/qwen4')"

# llama.cpp: бинарник и его .so (RUNPATH сборки невалиден — LD_LIBRARY_PATH
# задаётся в env модели, как у NInfer/Strata).
COPY --from=llamacpp-build /opt/llama-src/build/bin/llama-server /opt/llama/bin/
COPY --from=llamacpp-build /opt/llama-src/build/bin/libllama.so.1* /opt/llama/bin/
COPY --from=llamacpp-build /opt/llama-src/build/bin/libllama-common.so.1* /opt/llama/bin/
COPY --from=llamacpp-build /opt/llama-src/build/bin/libllama-server-impl.so /opt/llama/bin/
COPY --from=llamacpp-build /opt/llama-src/build/bin/libmtmd.so.1* /opt/llama/bin/
COPY --from=llamacpp-build /opt/llama-src/build/bin/libggml*.so.1* /opt/llama/bin/