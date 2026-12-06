# Research: поддержка Qwen4-35B-A3B в basalt (jesdga95/basalt)

Проверено 2026-12-05 по первоисточникам: GitHub `jesdga95/basalt` (main, HEAD `a52b57980`),
Hugging Face (org `jesdga`, `RadixArk`), сайт basalt.jgulfo.com.

## Вопрос

Как обстоит дело с Qwen4-35B-A3B в basalt (форк Strata): запускается ли он сегодня и на какой
версии/ветке, или поддержка в работе / отсутствует. Статус, артефакт, требования, engram, serve,
cross-ref с тикетом 02.

## Находки

1. **Статус: поддержка merged в `main`, в релизе её ещё нет.**
   - В main есть полные model-страницы `docs/models/qwen4-35b-a3b.md` и `docs/models/qwen4-moe.md`
     (архитектурный id `qwen4exp` — та же, что у Qwen3.8-Flash-Next), precision-страница
     `docs/precision/qwen4-35b-a3b.md`, реестр `docs/models/models.json` содержит запись
     `{"id": "Qwen4-35B-A3B", "type": "moe", "maxContext": 1048576, "input": ["text","image","video"],
     "maxGpus": 1, "expertsInRam": true, "pack": null, "guide": "qwen4-35b-a3b.md"}`.
   - Коммиты Qwen4-документации/драфтера датируются 2026-12-04 («qwen4exp: DFlash 2 is the default
     drafter on one card», «docs: the FP8 checkpoint route of Qwen4-35B-A3B») — т.е. поддержку
     присоединили 1–2 дня назад, после последнего релиза.
   - README (main) НЕ включает Qwen4 в таблицу «Models» (9 моделей, Qwen4 отсутствует), и FAQ сайта
     basalt.jgulfo.com тоже его не называет; но `docs/community.md` принимает community-раны
     `Qwen4-35B-A3B` как штатную модель, и в main уже лежат 6 community-ранов
     (`docs/community/runs/qwen4-35b-a3b/*.json`, свежайший 2026-12-05: RTX 5090 Laptop 24 GiB,
     WSL2, 106 GiB RAM, NVFP4, `--gpu 0 --max-context 66661 --kv int8`, decode 457 tok/s, struct
     594).
   - Релизы GitHub: последний — **v0.6.2 (2026-12-02)**, «0.6.1 with one fix»; Qwen4 в нём нет
     (релиз «Taken from main» до Qwen4-коммитов). README HF-пака прямо пишет:
     «Needs Basalt 0.7.0 or later (`main` until 0.7.0 is out)». То есть бинарники 0.6.2 (и наш
     образ с ними) Qwen4 не загрузят; нужен сбор `main` из исходников или релиз 0.7.0, которого
     на 2026-12-05 ещё нет.
   - В `data/profiles/` есть `qwen4exp-40x256.prof` (40 слоёв × 256 экспертов — форма Qwen4-35B-A3B;
     «the shipped profile ... was learned on that card» — RTX 5060 Ti 16 GiB) и
     `qwen4exp-48x512.prof` (форма Flash-Next); в `data/draft-vocab/` — `qwen4-mtp.txt`
     (687 КБ, словарь drafter'а). Это merged-поддержка, не эксперимент: у модели полные
     страницы quality/speed и реестр, а не метка community-run.

2. **Артефакт: готовый `.basalt`-пак на HF (org jesdga) — есть.**
   - `jesdga/Qwen4-35B-A3B-Basalt` (создан 2026-12-04, 119 лайков, 324 936 загрузок): один файл
     `Qwen4-35B-A3B-NVFP4.basalt`, 46 176 601 478 байт (46,2 ГБ / 43,0 GiB),
     SHA-256 `40f7b2c0449eef1bc0d4002776a88d307df57a3ed9e11b0bddf198e9a153dee9`
     (LFS oid тот же).
   - Состав пака (README HF-репо): роутинговые эксперты (256/слой, top-8) — NVFP4, «rounded from
     BF16 (Model Optimizer's rule)»; attention/GDN/shared-expert — Q6_K (с int8-копиями для
     tensor cores); router/GDN alpha/beta/indexer — BF16; hyper-connections (4 потока, rank 256) —
     int8; **per-layer n-gram table, token embedding, output head — Q8_0 («the n-gram table is
     read from the SSD»)**; MTP-drafter (собственный слой: Q8_0+BF16, Q2_0 эксперты) с draft
     vocabulary; DFlash 2 drafter (RadixArk, 0,8 ГБ BF16); vision tower — BF16.
   - Драйвер DFlash 2: `RadixArk/Qwen4-35B-A3B-Dflash2` (395 158 784 params BF16, 790 326 352 байт,
     «drafts a block of 7 tokens per pass»), уже встроен в паки (секция `dflash2`).
   - Конвертация (если свой): `python3 tools/convert/convert.py --checkpoint Qwen4-35B-A3B
     --out Qwen4-35B-A3B.basalt` — из официального BF16 (`Qwen/Qwen4-35B-A3B`); из
     `RadixArk/Qwen4-35B-A3B-NVFP4` (калиброванные экспертные масштабы — ближе к BF16 по KLD)
     команда та же, коды/масштабы сохраняются; из FP8-чекпоинта `Qwen/Qwen4-35B-A3B-FP8` — тоже
     та же команда (эксперты деквантуются и скругляются в NVFP4). DFlash 2 подключается
     `--drafter Qwen4-35B-A3B-Dflash2 --into ... --undo-dir UNDO`. Из GGUF: `--gguf`
     (llama.cpp Qwen4 GGUF конвертируются: слиянные `attn_qkv_gate`, `ssm_beta_alpha`,
     `hc_*_down_inject` разбиваются обратно) — `docs/model-file.md`, `docs/models/qwen4-moe.md`.
   - Формат файла `.basalt`: v2, magic `BASALTMF`, до 511 именованных секций с offset/size/SHA-256
     (`docs/model-file.md`).

3. **Требования движка.**
   - **CUDA 13** (README: «CUDA 13»; platforms.md: релизные архивы собраны с CUDA 13.0.2, нужен
     драйвер ветки R580+; в доках minor-версию выше 13.0 не фиксируют — наш 13.3 подходит).
     platforms.md отдельно: «615 builds before 615.71.09 make every reply loop endlessly» — наш
     патченный драйвер ровно 615.71.09, т.е. минимально допустимый. CUDA runtime (cudart, cuBLAS)
     нужен в PATH/libpath у архивов; есть и `Dockerfile` (образ на CUDA 13 base, сборка без GPU).
   - **glibc 2.38 / GLIBCXX_3.4.32 (GCC 13)** — для prebuilt-архивов (собираются на Ubuntu 24.04;
     на Ubuntu 22.04 не стартуют — собирать из исходников или в контейнере). Сборка: GCC 13+,
     CMake 3.24+, Python 3.12+, `cmake -S . -B build -DBASALT_MODELS=all` (или
     `-DBASALT_MODELS=qwen4exp` — один shape qwen4exp покрывает и Flash-Next, и Qwen4).
   - **Multi-GPU: не нужно.** `models.json`: `maxGpus: 1`; сравнительная таблица
     `docs/models/index.md` для Qwen4: «gpu-mode peer — not measured», «gpu-mode split — not
     measured», «Cards by default — the main card alone; on a 16 GB card the experts it cannot
     hold in RAM». DFlash 2 drafter работает только на одной карте («runs on one card (no layer
     split)»). Для Qwen4 P2P/peer-драйвер не задействуется; вторая карта (GPU1) остаётся
     полностью свободой — красная линия «≥512 MiB VRAM на GPU1» соблюдается с запасом.
   - **RAM для MoE (8+1 из 256):** модель с 16-GiB-картой держит нерезидентных экспертов в
     page-locked RAM-тире с адаптивными свапами (adaptive tier, shared expert tier). Референс из
     страницы модели: RTX 5060 Ti 16 GiB одна — «13.7 GiB on the card and 6.0 GiB of experts in
     RAM (17.5 GB page-locked), the expert cache hits 99.5% of routed experts; drafting, images,
     video, tools and parallel slots all run», 124/200/130 tok/s (conv/struct/prose). У нас
     59 GiB RAM — с запасом; на 5070 Ti 16 GiB поведение ожидаемо сопоставимым.

4. **Engram (20B n-gram-вложение, PLE).**
   - PLE-таблица живёт **внутри самого `.basalt`-файла и читается с SSD по требованию**, строка за
     строкой: «the n-gram table's rows are read from the SSD as they are needed» (32 GiB карта:
     все эксперты резидентные, таблица — с диска). Не резидент в RAM/VRAM, отдельный файл или
     флаг offload не нужны — offload на SSD встроен в механизм чтения.
   - По памяти файл ест ~20 GiB+ на диске (43,0 GiB пака, «most of it the n-gram table» — строчка
     модели: «One .basalt file (42.3 GiB, most of it the n-gram table, which is read from the
     SSD)»). В RAM/V-RAM держатся только буферы: page-locked «PLE rows at the largest chunk»
     (prompt buffer, `docs/models/qwen38-flash-next.md` → Memory). Флаг `--ple-io direct`
     упоминается в platforms.md (Windows-секция: читает через file cache) — на Linux чтение PLE
     из файла — штатный путь, отдельного тюнинга нет.
   - Для сравнения: в Strata PLE — отдельный GGUF (`Qwen4-35B-A3B-PLE-Q4.gguf`, `--ple-gguf`,
     `--mmap-experts`, issue #7981) — т.е. у basalt engram уже «упакован» в артефакт.

5. **Serve.**
   - Запуск: `hf download jesdga/Qwen4-35B-A3B-Basalt Qwen4-35B-A3B-NVFP4.basalt --local-dir
     models` затем `bin/basalt serve models/Qwen4-35B-A3B-NVFP4.basalt` (или
     `--config basalt_config.json`, config v2: `{"models":[{"model":"...","kv":"int8"}],
     "engine":{...},"server":{"port":8080}}`).
   - Конфигурация по модели: `--kv int8` (рекомендуется; fp16 — default), `--max-context`
     (default 8192, до 1 048 576), `--spec` default 8 (drafting on by default; `--spec 0` off),
     drafter: на одной карте по умолчанию **DFlash 2**, `--drafter mtp` — MTP, `--drafter
     dflash2` — явное. Greedy-вывод с drafting'ом bitwise равен обычному декодированию.
     До 64 параллельных слотов.
   - API: OpenAI и Anthropic на 127.0.0.1:8080 (сайт: «One file in, one endpoint out, on
     127.0.0.1 with the OpenAI and Anthropic APIs»).
   - Chat: собственный Qwen-кодер (`encoding_qwen4.py`, `serve/models/qwen4_encoding.py`), tool
     schemas, tool-результаты в своей роли, reasoning effort (`xhigh`, `high`, `low`, `off`) в
     system-повороте; стоп-маркеры `<|im_end|>` и `<|endoftext|>`; дефолты сэмплинга —
     `generation_config.json` чека (temp 1.0, top-p 0.95, top-k 20).
   - Vision: есть — `--vision dynamic` (default), изображения до 16 384 merged tokens (longest
     edge 16 777 216 px), видео до 12 288 merged tokens по умолчанию (`--video-max-tokens` до
     262 144, нужен FFmpeg). T.е. vision-путь у Qwen4 есть, как у Qwen3.8-27B.

6. **Cross-ref с тикетом 02 (strata-база) — что где проверено.**
   - Здесь (01, basalt): весь путь «engine-поддержка + артефакт + запуск» по basalt-main —
     qwen4exp-архитектура в main (docs/models, models.json, community-раны, profiles, draft-vocab),
     HF-пак `jesdga/Qwen4-35B-A3B-Basalt`, RadixArk DFlash 2, convert.py, требования (CUDA/glibc/
     single-GPU/RAM), PLE-с-SSD, serve-конфиг. Статус basalt: merged в main, не в релизе
     (нужен сбор main; 0.7.0 ещё нет).
   - Тикету 02 (strata) оставлено: анализ поддержки Qwen4 в самом Strata. Проверено здесь лишь
     минимальное: Strata тоже ведёт Qwen4 (поиску 304 issue/PR; arch `qwen4exp_q4_lite`,
     `.strata`-тиры Compact/Balanced/Ultra, PLE отдельным GGUF `--ple-gguf ...PLE-Q4.gguf` +
     `--mmap-experts`, active-PR'ы по vision-сайдкару и загрузке 2026-12-04/05). Детали — у 02.
   - Basalt — форк Strata (README → Credits: «Strata, the project Basalt forks (MIT)»);
     Qwen4-поддержка в basalt реализована поверх общего `qwen4exp`-shape (кernels собираются per
     shape), поэтому артефакты не перекрестны: basalt читает только `.basalt` (v2), страта —
     свои `.strata`/GGUF-пакеты.

## Вывод

**Запускается сегодня — на `main` (HEAD `a52b57980`, 2026-12-05), собранном из исходников
(CUDA 13, GCC 13+); в релизах ещё нет: последний v0.6.2 (2026-12-02) Qwen4 не знает, HF-пак
требует «Basalt 0.7.0 or later (`main` until 0.7.0 is out)».** Артефакт — готовый
`jesdga/Qwen4-35B-A3B-Basalt/Qwen4-35B-A3B-NVFP4.basalt` (43,0 GiB; experts NVFP4, dense Q6_K,
PLE Q8_0 с SSD-чтением, MTP+DFlash 2 drafter'ы, vision), SHA-256
`40f7b2c0449eef1bc0d4002776a88d307df57a3ed9e11b0bddf198e9a153dee9`. Конфиг — одна карта
(`"gpu": "0"`, maxGpus 1, P2P не нужен, GPU1 свободен), `kv int8`, `--max-context` по нужде,
DFlash 2 по умолчанию; на 16-GiB-карте ~6 GiB экспертов в page-locked RAM (17,5 GiB зафикс.) —
на наших 59 GiB RAM укладываемся. Engram (PLE) — внутри файла, строки читаются с SSD, резидентной
памяти не ест. Community уже гоняет модель на main (6 ранов в репо, 325k загрузок пака за сутки).

## Источники

- GitHub `jesdga95/basalt` (main `a52b57980`): `README.md` (Requirements, Quick start, Models-таблица, Credits),
  `docs/models/qwen4-35b-a3b.md`, `docs/models/qwen4-moe.md`, `docs/models/index.md`, `docs/models/models.json`,
  `docs/precision/qwen4-35b-a3b.md`, `docs/model-file.md`, `docs/building.md`, `docs/platforms.md`,
  `docs/community.md`, `docs/community/runs/qwen4-35b-a3b/02fbe748875e.json`, `docs/changelog/` (до 0.6.2),
  `data/profiles/`, `data/draft-vocab/` (listings GitHub API).
- Releases GitHub: v0.6.2 (2026-12-02) — последний; v0.5.0–0.5.5 body (Engram/Flash-Next-контекст).
- Коммиты `docs/models/qwen4-35b-a3b.md` (2026-12-04): `08b705d5`, `891bfb62`, `cfa5a59a`, `af7153c7`.
- Hugging Face: `jesdga/Qwen4-35B-A3B-Basalt` (README + tree: файл, размер, LFS oid/SHA-256, created 2026-12-04,
  downloads 324 936), `RadixArk/Qwen4-35B-A3B-Dflash2` (API: 395M params, 790 326 352 bytes),
  HF API `author=jesdga` (список паков).
- Сайт: basalt.jgulfo.com (FAQ-список моделей без Qwen4; quick start; 127.0.0.1 + OpenAI/Anthropic).
- Cross-ref (минимально, для 02): GitHub `Niko1221/Strata` — поиск «qwen4» (304 issue/PR), issue #7981, PR #8037.
