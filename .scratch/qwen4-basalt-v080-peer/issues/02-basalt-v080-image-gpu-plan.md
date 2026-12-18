# 02 — Образ с basalt v0.8.0 и `gpu-plan` под peer + nvfp4

**What to build:** образ роутера собирается с basalt, закреплённым на релизном теге `v0.8.0`, и поддерживает Qwen4 NVFP4 (включая DFlash 2, `nvfp4` KV и `vision dynamic`). На новом паке выполняется сухой прогон `--gpu-plan` для профиля `--gpu 0,1 --gpu-mode peer` с явным указанием main GPU0 и peer GPU1, резервом peer 1024 MiB, `--kv nvfp4`, `--max-running 2`, `--ple-io direct`, `--vision dynamic`, `--ram-reserve-mib 10240` и целевого `--max-context 1048576`; по результату плана фиксируется итоговый потолок контекста. Запасной план для `--kv int8` также снимается.

**Blocked by:** 01 — Новый NVFP4-пак на хосте, старый артефакт не тронут.

**Status:** resolved

- [x] Образ собирается с basalt ровно `v0.8.0`; версия/коммит движка и наличие vision-компонента подтверждены внутри образа.
- [x] `--gpu-plan` на новом паке выполнен для `--gpu 0,1 --gpu-mode peer --peer-reserve-mib 1024 --kv nvfp4 --max-running 2 --max-context 1048576 --ple-io direct --vision dynamic --ram-reserve-mib 10240`; полный вывод и числа сохранены как доказательство.
- [x] По выводу плана выбран наибольший `max-context` из цепочки `1048576 → 524288 → 262144`, при котором движок выдаёт два слота и все маршрутизируемые эксперты остаются в VRAM; выбор обоснован в комментарии к тикету.
- [x] Снят и сохранён запасной план для `--kv int8` (какой контекст и сколько слотов возможно).
- [x] Работающий прод-конфиг и стек этим тикетом не переключаются.

## Comments

**2026-12-18 — выполнен.**

### Образ с basalt `v0.8.0`

В `router/Dockerfile` пин basalt переведён с `a942f4483074` (main) на
релизный тег `v0.8.0` (`ARG BASALT_GIT_REF=v0.8.0`); сборка клонирует тег с
`--depth 1 --branch` и проверяет `git describe --tags --exact-match HEAD`.
Тег `v0.8.0` в `jesdga95/basalt` — аннотированный (объект тега
`e55eb3f277e801e3e42dd6457a643450e9f1055e`), указывает на коммит
`bb70ebecd4fa0a0413aceaa42922f36b3fe810b7`.

В v0.8.0 upstream убрал `requirements.txt`: зависимости заданы в
`pyproject.toml` и `uv.lock`, а CMake по умолчанию собирает `.venv` через `uv`.
Стадия сборки basalt отключает это (`-DBASALT_PYTHON_ENV=OFF`, чтобы не тянуть
`uv`/скачивание Python в build-стадию), runtime-стадия копирует `pyproject.toml`
и `uv.lock`, создаёт `.venv` на системном Python 3.14.4 образа и ставит
зависимости из `pyproject.toml` (также добавлен `basalt-vision`, который теперь
собирается в `bin/` вместе с движком). `basalt doctor` подтверждает, что версии
пакетов совпадают с `uv.lock`.

Сборка проверочного образа (прод-тег
`llm-server/router:v265-capy0.16.11-qwen4` не перезаписывался):

```bash
docker buildx build --load --progress=plain \
  -f router/Dockerfile \
  --build-context strata-src=/opt/strata-0.2.28 \
  --build-context qwen4-tokenizer=router/qwen4-tokenizer \
  --build-arg BASALT_GIT_REF=v0.8.0 \
  --build-arg CUDA_ARCHITECTURES=120 \
  -t llm-server/router:v265-capy0.16.11-qwen4-basalt0.8.0 \
  router/
```

Проверка внутри образа (`--gpus all`, `--entrypoint sh`):

```text
$ LD_LIBRARY_PATH=/usr/local/cuda-13.3/lib64 /opt/basalt/bin/basalt --version
v0.8.0

commit stamp: в /opt/basalt/bin/basalt и /opt/basalt/bin/basalt-bench найдено
bb70ebecd4 (первые 10 цифр коммита bb70ebecd4fa0a0413aceaa42922f36b3fe810b7)

$ ls -l /opt/basalt/bin/basalt-vision
-rwxr-xr-x 1 root root 2516672 Dec 18 07:36 /opt/basalt/bin/basalt-vision

$ LD_LIBRARY_PATH=/usr/local/cuda-13.3/lib64 /opt/basalt/bin/basalt-vision --help
usage: basalt-vision --model <model.basalt> [--gpu] [--threads N] [--max-tokens N]
  reads the projector in place from the model file's vision/mmproj section;
  reads "ENC <image> <output>" lines on stdin and writes each image's embeddings to <output>,
  and "ENCV <video> <output> [fps=F] [max_frames=N] [max_tokens=N]" lines, one record per group;
  --gpu runs the encoder on the GPU, else on the CPU

$ LD_LIBRARY_PATH=/usr/local/cuda-13.3/lib64 /opt/basalt/bin/basalt doctor --models-dir /models
basalt doctor: the NVIDIA driver 615.71.09 (CUDA 13.4)
basalt doctor: GPU 0 RTX 5070 Ti (12.0), GPU 1 RTX 5070 Ti (12.0)
basalt doctor: cuBLAS 13.5.1 (/usr/local/cuda-13.3/lib64/libcublas.so.13)
basalt doctor: RAM: 59 GiB total, 21 GiB available
basalt doctor: Python 3.14.4 (/opt/basalt/.venv/bin/python) with the packages uv.lock pins
basalt doctor: port 8080 on 127.0.0.1 is free
basalt doctor: disk: 483.1 GiB free for /models
basalt doctor: no problems found
```

### `--gpu-plan` для `nvfp4` на новом паке

Пак: `/opt/models/Qwen4-35B-A3B-Basalt-20261215/Qwen4-35B-A3B-NVFP4.basalt`
(из тикета 01), смонтирован в контейнер как `/models`.

Замечание по флагам: `--vision dynamic` — серверный флаг `basalt serve`
(в `serve/engine/modelfile.py` режим `dynamic` добавляет движку `--vision`).
У движка в v0.8.0 `--vision` булевый; попытка передать в `--gpu-plan` буквально
`--vision dynamic` завершается `basalt: error: unknown argument: dynamic`.
Поэтому эквивалентный план движка снят с `--vision`; поле `cards[].vision = 0`
ожидаемо: dynamic-энкодер берёт слоты кэша экспертов только на время чтения
изображения и не держит постоянную VRAM.

Прод-стек не переключался: Strata продолжает работать на GPU0/GPU1. Чтобы план
заменяющего старта учёл её VRAM, использован `--plan-reclaim-mib` со значениями
`nvidia-smi --query-compute-apps` (PID 2379776, `/opt/strata/engine/strata-q4`:
GPU0 — 14770 MiB, GPU1 — 13508 MiB); память дисплейных приложений GPU1 не
списывалась.

Команда:

```bash
docker run --rm --gpus all --entrypoint sh \
  -v /opt/models:/models:ro \
  llm-server/router:v265-capy0.16.11-qwen4-basalt0.8.0 -c '
export LD_LIBRARY_PATH=/usr/local/cuda-13.3/lib64
/opt/basalt/bin/basalt --model /models/Qwen4-35B-A3B-Basalt-20261215/Qwen4-35B-A3B-NVFP4.basalt --serve \
  --gpu 0,1 --gpu-mode peer --peer-reserve-mib 1024 --kv nvfp4 --max-running 2 --max-context 1048576 \
  --ple-io direct --vision --ram-reserve-mib 10240 \
  --plan-reclaim-mib 0:14770,1:13508 --gpu-plan
'
```

Полный вывод:

```json
{"arch":"qwen4exp","model":"Qwen4-35B-A3B","community_kv":"","quality_flags":"--spec 5 --adapt-swaps 0 --peer-adapt-swaps 0 --resident-experts","quality_window":"0","lossy":"","kv":{"supported":["fp16","int8","nvfp4","k8v4","k8v5"],"default":"fp16","experimental":["k8v5"]},"spec":8,"max_context":1048576,"devices":"0,1","cards":[{"visible":0,"token":"0","smi":0,"name":"RTX 5070 Ti"},{"visible":1,"token":"1","smi":1,"name":"RTX 5070 Ti"}],"mode":"peer","shares":[],"notes":[],"warning":"","error":"","visible_count":2,"memory":{"kv":"nvfp4","context":1048576,"verdict":"fits","why":"","experts":{"total":10240,"bytes":18119557120},"cards":[{"device":0,"visible":0,"role":"main","free":16390684672,"total":16707092480,"reclaimed":15487467520,"reserve":570425344,"weights":2732589056,"kv":{"bytes":103492608,"per_token":7300,"full":7728196608},"workspace":246043968,"runtime":549143404,"vision":0,"experts":{"count":6887,"full":2578,"bytes":12188116736,"share":0.6726},"used":15819385772},{"device":1,"visible":1,"role":"peer","free":15188426752,"total":16704602112,"reclaimed":14164164608,"reserve":1073741824,"weights":0,"kv":{"bytes":0,"per_token":0,"full":0},"workspace":0,"runtime":3522584,"vision":0,"experts":{"count":7973,"full":7973,"bytes":14110041344,"share":0.7786},"used":14113563928}],"host":{"experts":0,"expert_bytes":18119557120,"ple_mode":"direct","ple":0,"pinned":1258336620,"total":19377893740,"available":23895937024},"largest_context":{"fp16":{"starts":529408,"fits":372736},"int8":{"starts":962560,"fits":677888},"nvfp4":{"starts":1048576,"fits":1048576},"k8v4":{"starts":1048576,"fits":845824},"k8v5":{"starts":1048576,"fits":757760}}}}
```

Числа и выбор:

- `verdict = "fits"` (по определению плана — старт со всеми
  маршрутизируемыми экспертами на картах, и они остаются там при полном
  контексте), `why = ""`; `host.experts = 0` — ни один из 10240
  маршрутизируемых экспертов (18 119 557 120 байт) не уходит на CPU/в RAM;
  на картах при полном контексте 2578 (main) + 7973 (peer) = 10 551 слот
  экспертов на 10 240 экспертов (на peer есть копии, сумма покрывает весь
  набор);
- `--max-running 2` разворачивается в `batch = 2` (два слота): план считает
  оконные буферы и состояние под два слота, `kv-pool` по умолчанию (`on`) даёт
  слотам расти из общего пула до полного `max-context`; при 1048576 объём KV
  nvfp4 — 103 492 608 байт на старте и 7 728 196 608 байт при полном контексте
  (7300 байт/токен);
- main GPU0: `used = 15 819 385 772` при `free = 16 390 684 672`
  (reserve 570 425 344 = 544 MiB), peer GPU1: `used = 14 113 563 928` при
  `free = 15 188 426 752` (reserve 1 073 741 824 = 1024 MiB);
- `memory.largest_context.nvfp4 = {"starts": 1048576, "fits": 1048576}` —
  верхняя точка цепочки 1048576 уже удовлетворяет условию, поэтому выбран
  **`--max-context 1048576`**, переходы к 524288/262144 не требуются.
  Фактическое число выданных слотов (`engine.batch_slots_granted = 2`) будет
  подтверждено стартовым логом/метриками в тикете 03 при прод-переключении;
  план на текущем снимке свободной VRAM даёт `fits`.

### Запасной план для `--kv int8`

Тот же профиль и `--vision`, но `--kv int8`.

На целевом 1048576:

```bash
... --kv int8 --max-running 2 --max-context 1048576 \
  --ple-io direct --vision --ram-reserve-mib 10240 \
  --plan-reclaim-mib 0:14770,1:13508 --gpu-plan
```

Полный вывод:

```json
{"arch":"qwen4exp","model":"Qwen4-35B-A3B","community_kv":"","quality_flags":"--spec 5 --adapt-swaps 0 --peer-adapt-swaps 0 --resident-experts","quality_window":"0","lossy":"","kv":{"supported":["fp16","int8","nvfp4","k8v4","k8v5"],"default":"fp16","experimental":["k8v5"]},"spec":8,"max_context":1048576,"devices":"0,1","cards":[{"visible":0,"token":"0","smi":0,"name":"RTX 5070 Ti"},{"visible":1,"token":"1","smi":1,"name":"RTX 5070 Ti"}],"mode":"peer","shares":[],"notes":[],"warning":"","error":"","visible_count":2,"memory":{"kv":"int8","context":1048576,"verdict":"no","why":"--max-context 1048576: its KV leaves the main card's expert cache 0 slots, a token needs 320","experts":{"total":10240,"bytes":18119557120},"cards":[{"device":0,"visible":0,"role":"main","free":16390684672,"total":16707092480,"reclaimed":15487467520,"reserve":570425344,"weights":2732589056,"kv":{"bytes":123153408,"per_token":12100,"full":12761361408},"workspace":246043968,"runtime":549143404,"vision":0,"experts":{"count":6876,"full":0,"bytes":12168649728,"share":0.6715},"used":15819579564},{"device":1,"visible":1,"role":"peer","free":15188426752,"total":16704602112,"reclaimed":14164164608,"reserve":1073741824,"weights":0,"kv":{"bytes":0,"per_token":0,"full":0},"workspace":0,"runtime":3522584,"vision":0,"experts":{"count":7973,"full":7973,"bytes":14110041344,"share":0.7786},"used":14113563928}],"host":{"experts":2267,"expert_bytes":18119557120,"ple_mode":"direct","ple":0,"pinned":1258336620,"total":19377893740,"available":23804059648},"largest_context":{"fp16":{"starts":529408,"fits":372736},"int8":{"starts":962560,"fits":677888},"nvfp4":{"starts":1048576,"fits":1048576},"k8v4":{"starts":1048576,"fits":845824},"k8v5":{"starts":1048576,"fits":757760}}}}
```

Итог: `verdict = "no"`, `why = "--max-context 1048576: its KV leaves the
main card's expert cache 0 slots, a token needs 320"`; KV int8 на 1M —
12 761 361 408 байт (12100 байт/токен), главной карте не остаётся слотов
экспертов. Даже с `--max-running 1` результат тот же (`verdict = "no"`).
`largest_context.int8 = {"starts": 962560, "fits": 677888}`.

Пробный план на максимальном `fits`-контексте 677888 с двумя слотами:

```bash
... --kv int8 --max-running 2 --max-context 677888 \
  --ple-io direct --vision --ram-reserve-mib 10240 \
  --plan-reclaim-mib 0:14770,1:13508 --gpu-plan
```

Полный вывод:

```json
{"arch":"qwen4exp","model":"Qwen4-35B-A3B","community_kv":"","quality_flags":"--spec 5 --adapt-swaps 0 --peer-adapt-swaps 0 --resident-experts","quality_window":"0","lossy":"","kv":{"supported":["fp16","int8","nvfp4","k8v4","k8v5"],"default":"fp16","experimental":["k8v5"]},"spec":8,"max_context":677888,"devices":"0,1","cards":[{"visible":0,"token":"0","smi":0,"name":"RTX 5070 Ti"},{"visible":1,"token":"1","smi":1,"name":"RTX 5070 Ti"}],"mode":"peer","shares":[],"notes":[],"warning":"","error":"","visible_count":2,"memory":{"kv":"int8","context":677888,"verdict":"fits","why":"","experts":{"total":10240,"bytes":18119557120},"cards":[{"device":0,"visible":0,"role":"main","free":16390684672,"total":16707092480,"reclaimed":15487467520,"reserve":570425344,"weights":2732589056,"kv":{"bytes":123153408,"per_token":12100,"full":8276036608},"workspace":246043968,"runtime":543212396,"vision":0,"experts":{"count":6879,"full":2272,"bytes":12173958912,"share":0.6718},"used":15818957740},{"device":1,"visible":1,"role":"peer","free":15186132992,"total":16704602112,"reclaimed":14164164608,"reserve":1073741824,"weights":0,"kv":{"bytes":0,"per_token":0,"full":0},"workspace":0,"runtime":3522584,"vision":0,"experts":{"count":7972,"full":7972,"bytes":14108271616,"share":0.7785},"used":14111794200}],"host":{"experts":0,"expert_bytes":18119557120,"ple_mode":"direct","ple":0,"pinned":1258336620,"total":19377893740,"available":23715848192},"largest_context":{"fp16":{"starts":529408,"fits":372736},"int8":{"starts":962560,"fits":677888},"nvfp4":{"starts":1048576,"fits":1048576},"k8v4":{"starts":1048576,"fits":845824},"k8v5":{"starts":1048576,"fits":757760}}}}
```

Запасной вариант int8:

- все 10240 экспертов на картах (`verdict = "fits"`, `host.experts = 0`;
  при полном контексте main `full` 2272 + peer `full` 7972 = 10 244 ≥ 10240)
  с двумя слотами (`--max-running 2`) на контексте **677888**; KV int8 —
  8 276 036 608 байт (12100 байт/токен);
- `starts = 962560`: стартует, но эксперты уходят в RAM (на 962560
  `verdict = "ram"`, `host.experts = 1903`), поэтому для требования «все
  эксперты в VRAM» не подходит;
- если выбирать только из цепочки тикета 1048576 → 524288 → 262144, для int8
  максимум — 524288 (тоже проверено: `verdict = "fits"`); граница `fits` у int8
  чуть плавает (677888–689152 в разных прогонах) из-за свободной памяти
  дисплейной GPU1, поэтому снимок 677888 — на момент сохранённого вывода;
- на 1048576 int8 не стартует ни с двумя, ни с одним слотом.

### Прод-конфиг и стек

`router/config.yaml`, `router/config.d/*`, запущенный контейнер `llama-swap`,
установленный прод-образ `llm-server/router:v265-capy0.16.11-qwen4` и
работающий движок Strata не менялись; коммитов в репозиторий не делалось.
Изменён только `router/Dockerfile` (пин basalt `v0.8.0` и адаптация Python-окружения
v0.8.0), проверочный образ собран под отдельным тегом
`llm-server/router:v265-capy0.16.11-qwen4-basalt0.8.0`.
