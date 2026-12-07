# Task: финальный образ и прод-конфиг llama-swap с Qwen4

Status: resolved
Type: task
Blocked by: 11

## Question

(AFK) Внести выбранный портфель в прод-конфиг и собрать финальный образ.

Требования:

- `router/Dockerfile`: пины/стадии движков из тикета 04 (basalt, Strata
  0.2.x, llama.cpp), точные версии/хэши; новый тег образа; не сломать
  NInfer и `qwen3.8-27b`.
- `router/config.d/`: новые записи моделей с ID из решения 11, `cmd`,
  `proxy`/`checkEndpoint` где нужно, `capabilities` (text/image, tools,
  context), `stripParams`; RAM-гейты/launch-скрипты для strata/basalt.
- `router/config.yaml`: `hooks.on_startup` — по решению 11; проверить, что
  листинг `/v1/models` честный, без 404-ловушек.
- `router/docker-compose.yaml`: маунты артефактов Qwen4 (RO), env/ulimits,
  если нужны; тег образа.
- Удаление `strata-iq3`/`strata-iq2` — только если так решено в 11.
- Сборка без запуска на GPU (build); проверка `docker compose config`.

Resolved when: финальный образ собран, конфиги лежат в репозитории, Answer
содержит тег, дифф конфигов и пины; тикет 14 может поднимать стек.

## Answer

Сделано 2026-12-07.

**Финальный образ:** `llm-server/router:v265-capy0.16.11-qwen4`
(`9d1cc1ad3490`, 6.25 GB) — собран `docker build -f router/Dockerfile` с
`--build-context strata-src=/opt/strata-0.2.28 --build-context
qwen4-tokenizer=.scratch/qwen4-deployment/buildctx/qwen4-tokenizer`;
`docker compose up -d --wait` поднял стек (оба контейнера healthy).

**Пины в Dockerfile:** basalt main `a942f4483074` (v0.7.0+фиксы #1540);
Strata `v0.2.28` = `e654c31512` (движок 0.1.75.0, дерево engine/ +
terminal/); NInfer `v0.16.11`; llama-swap v265; CUDA 13.3 runtime из
ggml-образа b10438. llama.cpp-стадия удалена (в прод не идёт, тикет 08).
Strata 0.1.45 и её паки из образа убраны.

**Прод-конфиг:**
- `router/config.d/20-ninfer.yaml` — без изменений (`qwen3.8-27b`);
- `router/config.d/40-qwen4-basalt.yaml` — `qwen4-35b-a3b-basalt` (basalt
  serve, `--gpu 0 --kv int8 --max-context 262144 --vision dynamic
  --max-running 1`, ctx 262144, `stripParams: repetition_penalty`);
- `router/config.d/50-qwen4-strata.yaml` — `qwen4-35b-a3b-strata`
  (лаунчер с гейтом 20971520 KiB, конфиг `router/strata/strata-qwen4-q6.container.json`:
  `strata-q4`, pack-q6/trunk40-q6 в `/models/Qwen4-35B-A3B-GGUF/prepared`,
  engram Q8_0, `--gpu 0,1 --layer-split auto --kv int8 --spec 2`);
- `router/config.d/30-strata.yaml` и `strata-iq2/iq3.container.json`
  **удалены** (решение 11); `router/config.yaml` — заголовок и прелоад
  `qwen3.8-27b` без изменений;
- `router/docker-compose.yaml` — новый образ, additional contexts
  (`strata-src=/opt/strata-0.2.28`, `qwen4-tokenizer`), маунты
  `/opt/strata/{packs,mtp,data}` убраны (нужны только `/opt/models` и
  launcher-каталог `./strata`);
- `router/strata/strata-launch.sh` — без изменений логики (RAM-гейт).

**Артефакты в /opt/models:** подготовлены `Qwen4-35B-A3B-GGUF/prepared/
trunk40-q6.gguf` (28.3 GB) и `pack-q6/` (782 MB) — скрипт
`harness/init-qwen4-models.sh`; engram Q8_0 уже там.

**Проверка:** образ — `basalt v0.7.0`, `strata 0.1.75.0` (flash_next и
q4_lite), `strata-q4-lite 0.1.75.0`, tokenizer/профиль на месте, старого
пака нет; стек — `/v1/models` = `qwen3.8-27b`, `qwen4-35b-a3b-basalt`,
`qwen4-35b-a3b-strata`; basalt через `:8080` ответил за 23 c (холодный
старт), strata — 28.5 c, `qwen3.8-27b` — swap-back OK. `docker compose
config -q` — валиден.
