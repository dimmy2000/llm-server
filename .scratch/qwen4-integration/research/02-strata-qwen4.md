# Research: поддержка Qwen4-35B-A3B в Strata

## Вопрос

Запускается ли Qwen4-35B-A3B в Strata (Niko1221/Strata) — на какой версии
(контейнерный 0.1.45 в образе роутера; нативная линейка в `/opt/strata`), в
каких форматах весов, или поддержка в работе / отсутствует. Пункты тикета 02:
upstream (релизы/issues после 0.1.45), локальный код `/opt/strata`, форматы
весов, engram 20B (бюджет 59 ГиБ RAM), serve/OpenAI API/reasoning-словарь,
cross-ref с basalt (тикет 01).

## Находки

1. **Скорректировка по Notes карты**: `/opt/strata` — НЕ 0.1.44-линейка, а
   ровно тег **v0.1.45** (`git describe --exact-match` → `v0.1.45`, тег совпадает
   с upstream-релизом от 2026-10-17). В дереве `git status` чисто (кроме
   install-logs/ и soak-скриптов). Т.е. хостовая копия = та же версия, что и в
   контейнере, и она уже содержит путь Qwen3.6 (находка 2).

2. **Поддерживаемые архитектуры в 0.1.45 — ровно две**.
   `include/strata/artifact/model_family.hpp`:
   ```cpp
   inline ModelFamily model_family_from_arch(const std::string& arch) {
       if (arch == "qwen4exp") return ModelFamily::Qwen4Exp;
       if (arch == "qwen35moe") return ModelFamily::Qwen35Moe;
       return ModelFamily::Unknown;
   }
   ```
   - `qwen4exp` = **Qwen3.8-Flash-Next** (наш прод-модель qwen3.8-27b) и её
     варианты (Swift 1.5, Coder) — комментарий в том же файле.
   - `qwen35moe` = **Qwen3.6-35B-A3B** (Unsloth MTP-GGUF): полный путь в
     `src/qwen35/q36_engine.cu` (~213 KB), `strata` переключается на него по
     архитектуре файла; docs/QWEN36.md: «Strata runs Qwen3.6-35B-A3B (35B
     mixture of experts, 3B active, 256 experts, top-8) from Unsloth's GGUFs
     with the MTP layer (UD-Q4_K_XL, UD-Q6_K_XL, Q8_0) on its own engine path
     (`src/qwen35`…); pick it in setup (`--family qwen36`)».
   - Всё другое отказывается с текстом «this is not a model family Strata
     knows» (`check_architecture`, `gguf_reader.hpp:803-819`). **Qwen4
     (`qwen4_moe`) в 0.1.45 нет** — ни в архитектуре-гарде, ни в
     `git log --grep Qwen4` локальной истории.

3. **Qwen4-35B-A3B (HF) — новая архитектура, не сводимая к qwen35moe**.
   `Qwen/Qwen4-35B-A3B` (обновлён 2026-12-04): `model_type: qwen4_moe`,
   `architectures: [Qwen4MoeForConditionalGeneration]`, text_config: 40
   слоёв + `mtp_num_hidden_layers: 1`, `num_experts: 256` /
   `num_experts_per_tok: 8` + `shared_expert_intermediate_size: 512`,
   hidden 2048, GDN (`linear_num_value_heads: 32`) 3:1 с full-attention
   (`full_attention_interval: 4`), `max_position_embeddings: 1048576` (1M),
   vision `qwen4_moe_vision` (depth 27, out_hidden 2048). В отличие от
   предшественника `Qwen/Qwen3.6-35B-A3B` (`model_type: qwen3_5_moe`, 256K
   контекста, без этих полей) у Qwen4 есть: **hc_count: 4 / hc_lowrank: 256**
   (hyper-connections), **indexer** (sparse attention: `indexer_budget: 2048`,
   `indexer_n_heads: 4`, `indexer_head_dim: 128`) и **engram/PLE**
   (`ngram_size: 3`, `ngram_vocab_size_base: 10000000`, `heads_per_ngram: 8`,
   `ple_layer_ids: [2]`, `ple_embed_dim: 2048`). Т.е. Qwen4 — та же базовая
   геометрия Qwen3.6 + hc + sparse-indexer + ngram + 1M контекста; локальный
   задел в 0.1.45 покрывает компоненты: ядра GDN (`gdn.cu`, `native_gdn.cu`),
   QSA-спарс-внимания с индексером (`native_qsa_indexer.cu`,
   `native_qsa_score.cu`, `qsa_prompt_attn.cu` — у Flash-Next те же hc/indexer:
   `Qwen/Qwen3.8-Flash-Next` config имеет `hc_count: 4`, `indexer_*`,
   `ngram_size: 3`, `ngram_vocab_size_base: 20000000`), PLE/n-gram reader
   (`src/ngram/ple_reader.cpp`: таблица 320 001 536 строк × 90 B, IQ4_NL
   26,8 ГиБ / FP8 51,2 ГиБ, «never held in RAM: every row comes from an
   unbuffered 4 KiB read»), expert-arena в page-locked RAM
   (`src/core/pinned.cu` — «the pinned host arena and the parallel expert
   load», `arena_pin_cap_gib`). Но ни один из этих путей не знает
   архитектуру `qwen4_moe` — т.е. это компоненты, а не готовая поддержка.

4. **Upstream: Qwen4 добавлен в v0.2.26 (2026-12-04), актуальная v0.2.28
   (2026-12-05)**. Релиз v0.2.26 (github.com/Niko1221/Strata/releases):
   «**Qwen4-35B-A3B is in Strata.** It has its own engine, `strata-q4-lite`,
   next to the engine you already have: one download with two programs,
   `strata-q4-lite` for the `.strata` tiers and a `strata` built for Qwen4 for
   the Unsloth GGUF files… `.strata` builds work with up to 512K tokens of
   context, the Unsloth GGUF files with up to 1M.» NVIDIA: CUDA 12.9/13.0,
   «Pascal and newer, including the RTX 50 series» (т.е. наши sm_120 в
   поддержке); AMD, Intel Arc (Linux), macOS. Прогонка качества 36-ти
   промптов прошла на RTX 3060/3090/4090/**5070**/5090/A6000 и др. v0.2.27:
   картинками в UD-GGUF, Arc, `--drafting off`. v0.2.28: «The UD GGUF builds
   read pictures in the app» (чтение картинок на NVIDIA/AMD доведено),
   HF/ModelScope-источники, Mac-дополнения. Т.е. между нашим 0.1.45 (2026-10-17)
   и Qwen4 — ~50 релизов; Qwen4-фичи появились только в 0.2.x.

5. **Форматы весов Qwen4 для Strata 0.2.26+** (репозиторий
   `strata-engine/Qwen4-35B-A3B-Strata`, обновлён 2026-12-04, SHA-256 в README):
   - **`.strata` QAT-паки** (quantization-aware, «trained, not only rounded»):
     Compact 11,49 GB (сред. 2,13 б/вес эксперта), Balanced 22,64 GB (4,85),
     Ultra 28,08 GB (6,21); точность против BF16: 89,3% / 96,8% / 97,6%
     совпадения следующего токена. Пак = dense-части + 10 240 экспертов
     (256 × 40) + «small guide of about 0,16 GiB» — route-prior, «which
     experts are likely to be needed next… fetch them from RAM or the drive
     ahead of time».
   - **Обязательная PLE-таблица (engram)**: `Qwen4-35B-A3B-PLE-Q4.gguf` 11,52 GB
     и `Qwen4-35B-A3B-PLE-Q8_0.gguf` 21,76 GB — «The model's lookup table… On a
     PC with plenty of RAM, Strata takes the more precise 21,76 GB version
     instead. **It takes no graphics memory**» — т.е. на SSD (см. п. 6).
   - **MTP — отдельный опциональный файл**: `Qwen4-35B-A3B-MTP.strata` 0,38 GB
     («Optional draft file. Makes answers faster and leaves them unchanged»;
     0.2.26: «the MTP draft file» как второй optional extra). Отдельно —
     `unsloth/Qwen4-35B-A3B-GGUF`: папки BF16, **MTP** (своё каталога), Q8_0,
     UD-IQ1_M…UD-Q8_K_XL.
   - **Loop-аддон**: `Qwen4-35B-A3B-Loop.safetensors` 0,15 GB — «lets the
     model go over its reasoning a second time», выключен по умолчанию
     («Loop is off unless you ask for it», 0.2.28).
   - **Vision**: `Qwen4-35B-A3B-Vision.strata` 0,89 GB — «The part that reads
     images. Not yet measured with these packs» (0.2.26); чтение картинок в
     приложении доведено в 0.2.28.
   - **NVFP4 для Qwen4 — пока нет**: в релизных артефактах 0.2.26-0.2.28 нет
     NVFP4; открыт issue **#7840 «[Engine] Qwen4 NVFP4 direct hybrid expert
     packs»** (2026-12-04). (NVFP4 в локальном 0.1.45 есть, но только для
     Flash-Next: docs/NVFP4.md — «The engine can serve a Qwen3.8-Flash-Next
     whose routed experts are NVFP4, as NVIDIA's ModelOpt stores them». Для
     Qwen3.6 тоже не заявлено.)

6. **Engram 20B: SSD, не RAM — на бюджет 59 ГиБ не давит**. Механика из
   локального кода (та же архитектура, что и в Qwen4 — поля `ngram_*`/`ple_*`
   совпадают): `include/strata/ngram/ple_reader.hpp` — «The table is 320,001,536
   rows of 90 bytes (IQ4_NL, 26.8 GiB) or 160 (FP8 E4M3, 51.2 GB) and is never
   held in RAM: every row comes from an unbuffered 4 KiB read
   (platform::DirectFile)»; строки кэшируются в ограниченном row-cache
   (90 B/строка, clock eviction; «1M rows (~95 MB) would serve up to ~82% of
   reads»). Для Qwen4 таблица меньше (base 10M): 11,52 GB (Q4) / 21,76 GB
   (Q8_0) — файл на диске, VRAM не занимает. Итог по RAM: engram добавляет
   ~О(100 МБ) row-cache, а не гибы; цена — 11,5/21,8 GB на диске. Page-locked
   RAM занимает **экспертная арена** (как у текущих strata-ID, `pinned.cu`):
   [INFERENCE, арифметика из README] эксперты 256×40×3×2048×512 ≈ 32,2B params;
   Compact ≈ 8,5 GiB, Balanced ≈ 19,5 GiB, Ultra ≈ 24,9 GiB expert-данных.
   На 2×16 ГиБ (32 ГиБ VRAM, P2P): Compact/Balanced почти влезает в VRAM, Ultra
   потребует ~10-16 ГиБ page-locked RAM сверх — по масштабу меньше текущих
   арен 47/36 ГиБ, но соседство с резидентной ареной — вопрос тикета 05.

7. **Serve**: `serve/server.py` (локальный 0.1.45) — «OpenAI and Anthropic
   endpoints over any engine that maps token ids to tokens» (строка 1),
   запуск `python -m serve.server --engine strata --config strata.json
   --port 8080 (the real engine, resident)`; `StrataEngine` держит один
   резидентный `strata --serve` (weights, expert arena, VRAM-tier — грузятся
   один раз). OpenAI API = /v1/chat/completions + Responses-style;
   картинок через `strata-vision`/mmproj. **Reasoning-словарь**
   (`serve/frontend.py`, EFFORT): `{"none": None, "off": None, …, "low":
   "low", "medium": "medium", "high": "xhigh", "xhigh": "xhigh", …}` — т.е.
   наша карта `xhigh|high|low|off` покрывается целиком (high ≡ xhigh; off →
   `enable_thinking: false`); уровень не параметр движка, а kwarg чат-шаблона
   (`reasoning_effort` в `chat_template.jinja`: «The model's template knows
   low, medium and xhigh (its default)»), плюс опциональный EFFORT_TEXT-turn
   при `effort_position: "end"` (#458). Для Qwen4 тот же серверный слой
   применим при условии, что шаблон Qwen4 знает уровни — вопрос карты модели
   (тикет 05).

8. **Cross-ref с basalt (тикет 01)**: Qwen4-поддержка в Strata — нативная
   upstream-фича (0.2.26, движок `strata-q4-lite` своей команды; артефакты в
   официальном `strata-engine/*` с QA-номерами), не «из форка». Если Qwen4
   уже есть и в basalt (форк Strata по README), вероятные источники: либо
   синхронизация с upstream 0.2.x, либо независимая портировка — проверить по
   тикету 01 (локальных исходников basalt в `/opt` нет; артефакты
   `jesdga/Qwen4-35B-A3B-Basalt` и `SC117/Qwen4-35B-A3B-abliterated-Strata`
   существуют на HF — метаданные для тикета 04). «Вернётся ли в strata» —
   вопрос риторический: Qwen4 уже в strata upstream.

9. **Свежие upstream-issues по Qwen4 (159 всего, поиск «Qwen4» в title,
   2026-12-05)** — поддержка живая и ещё матурится; два релевантны нам:
   **#7880 «Dual 5080 setup, QWEN4-35B-A3B not using both GPUs»** и
   **#7959 «Qwen4 35B dual card setup not working (5080 + 2080)»** — двух-
   карточный режим (наша конфигурация 2×5070 Ti) в первых релизах нестабилен;
   #8112 — баг tool-markup retry для family=="qwen4" (агентные сценарии —
   наш случай); #7840 — NVFP4. Контекст: `.strata`-паки 512K, 1M обещан
   «in the next release» (0.2.26, known limits); Unsloth-GGUF уже 1M.

## Вывод

**Qwen4-35B-A3B запускается на Strata начиная с v0.2.26 (2026-12-04, актуально
v0.2.28 от 2026-12-05) — не в нашем 0.1.45.** Локальный 0.1.45 (и хостовый
`/opt/strata`, тоже v0.1.45, а не 0.1.44 — поправка к Notes) знает только
`qwen4exp` (Qwen3.8-Flash-Next) и `qwen35moe` (Qwen3.6-35B-A3B — ближайший
родственник Qwen4, полный путь `src/qwen35` в том же 0.1.45); архитектура
`qwen4_moe` в нём отсутствует и будет отказана гардом. Путь: обновление
strata 0.1.45 → 0.2.26+ (пересборка/новый образ — допустимо по решению
владельца 2026-12-05), после чего доступны: `.strata` QAT-паки
Compact/Balanced/Ultra (11,5/22,6/28,1 GB; NVFP4 ещё нет — issue #7840) +
обязательная PLE-таблица 11,52/21,76 GB (SSD, VRAM не берёт, RAM — только
ограниченный row-cache ~О(100 МБ)), опциональные MTP (0,38 GB), Loop
(0,15 GB), Vision (0,89 GB); Unsloth-GGUF (UD-Q4…Q8, 1M-контекст) как
альтернатива. Для наших 2×16 ГиБ: Compact/Balanced в VRAM, Ultra — hybrid c
page-locked RAM; учесть открытые баги двух-карточного режима (#7880/#7959) —
красная линия ≥512 МиБ на GPU1 проверяться будет в тестах следующей карты.

## Источники

- GitHub: https://github.com/Niko1221/Strata/releases — v0.2.28 (2026-12-05),
  v0.2.27 (2026-12-04), v0.2.26 (2026-12-04, «Qwen4-35B-A3B is in Strata»),
  v0.1.45 (2026-10-17, «Qwen3.6-35B-A3B reads pictures…»); поиск issues
  `repo:Niko1221/Strata Qwen4 in:title` (159; #7840, #7880, #7959, #8112).
- HF: https://huggingface.co/strata-engine/Qwen4-35B-A3B-Strata (README:
  паки, PLE/MTP/Loop/Vision, SHA-256, «requires Strata 0.2.26 or newer»);
  https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF (tree: BF16, MTP, Q8_0,
  UD-*); https://huggingface.co/Qwen/Qwen4-35B-A3B (config.json: qwen4_moe,
  mtp, hc, indexer, ngram/ple, 1M, vision); https://huggingface.co/Qwen/Qwen3.6-35B-A3B
  (config.json: qwen3_5_moe, 256K, без hc/indexer/ngram);
  https://huggingface.co/Qwen/Qwen3.8-Flash-Next (config.json: qwen4_exp_text,
  hc_count 4, indexer, ngram base 20M).
- Локально (read-only, `/opt/strata`, тег v0.1.45): `docs/QWEN36.md`,
  `docs/MODELS.md`, `docs/NVFP4.md`, `include/strata/artifact/model_family.hpp`,
  `include/strata/artifact/gguf_reader.hpp` (guards), `tests/core/model_family_test.cpp`
  (geometry Qwen3.6: hidden 2048, 40+1 MTP, «no hyper-connections, no
  indexer»), `src/ngram/ple_reader.cpp` + `include/strata/ngram/ple_reader.hpp`
  (engram-таблица: SSD, row-cache), `src/core/pinned.cu` (pinned expert
  arena), `serve/server.py` (OpenAI/Anthropic endpoints, резидентный
  `strata --serve`), `serve/frontend.py` (EFFORT: off/low/medium/high≡xhigh).
