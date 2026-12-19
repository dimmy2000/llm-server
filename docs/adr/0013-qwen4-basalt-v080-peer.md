# ADR-0013: Qwen4-basalt на basalt v0.8.0 — peer, nvfp4 KV, контекст 1M и парковка сессий

Status: принято 2026-12-18 (владелец; приёмка — тикет 05 карты
`qwen4-basalt-v080-peer`, история — в git).

Обновляет ADR-0012 в части basalt: пункт 1 решения (одна карта, ctx
262144), пункт 2 (пин main `a942f448`) и память basalt в «Последствиях».

Обновление 2026-12-19: Strata и шов model-hooks выведены ADR-0014; конфиг
basalt ниже остаётся действующим, публичный ID — единственный.

## Контекст

Прод-`qwen4-35b-a3b-basalt` по ADR-0012 — basalt main на old-form паке
(46.2 ГБ), одна карта, `--kv int8`, ctx 262144, один слот. Профиль занимал
~13 ГиБ GPU0 из 16 ГиБ, GPU1 не использовалась, второй слот на 256K не
влезал.

К 2026-12-18 upstream выпустил basalt v0.8.0 и официальный NVFP4-пак
Qwen4-35B-A3B (34.4 ГБ): поддержка Qwen4 NVFP4, DFlash 2, `nvfp4` KV,
`--gpu-mode peer` (две карты: main + peer) и динамического
vision-энкодера. Сухой прогон `--gpu-plan` на новом паке (тикет 02) дал
при `--gpu 0,1 --gpu-mode peer --peer-reserve-mib 1024 --kv nvfp4
--max-running 2 --max-context 1048576` вердикт `fits`: все 10 240
маршрутизируемых экспертов (18 119 557 120 байт) остаются в VRAM, план
выдаёт два слота, KV-пул nvfp4 — 10.6 ГиБ elastic (7300 байт/токен,
полный 1M-контекст одного слота — 7.2 ГиБ).

Запасной план `--kv int8` на 1048576 — `verdict = no`: KV 11.9 ГиБ
оставляет main-карте 0 слотов экспертов (и с одним слотом тоже). Предел
`fits` для int8 с двумя слотами — 677888 (снимок 2026-12-18; граница
плавает от свободной памяти дисплейной GPU1), в цепочке тикета
1048576 → 524288 → 262144 — 524288.

## Решение

1. **Движок** — релизный тег `v0.8.0`
   (`bb70ebecd4fa0a0413aceaa42922f36b3fe810b7`) в `router/Dockerfile`
   (`BASALT_GIT_REF=v0.8.0`). В v0.8.0 нет `requirements.txt`: зависимости
   ставятся из `pyproject.toml` по `uv.lock` в `.venv` на системном
   Python 3.14.4; в образ входит sidecar `basalt-vision`.
2. **Артефакт** — официальный NVFP4-пак
   `/opt/models/Qwen4-35B-A3B-Basalt-20261215/Qwen4-35B-A3B-NVFP4.basalt`
   (34 384 266 513 байт, SHA-256
   `09bc931b1a7b8e2544fcc2b9d8c567f72e778fd4b4cbad0d7c21f7a74e3d07c0`).
   Старый old-form пак 46.2 ГБ остаётся на диске нетронутым как точка
   отката.
3. **Запуск** — `--gpu 0,1 --gpu-mode peer --peer-reserve-mib 1024`
   (main — недисплейная GPU0, peer — дисплейная GPU1), `--kv nvfp4`,
   `--max-context 1048576`, `--max-running 2`, `--vision dynamic`,
   `--ple-io direct`, `--ram-reserve-mib 10240`.
4. **Парковка сессий** — RAM-ярус 28 GiB / 14 разговоров
   (`--conversation-cache-mib 28672 --conversation-cache-slots 14`),
   страховочный порог свободной RAM 10 GiB
   (`--conversation-cache-min-free-mib 10240`), дисковый ярус 64 GiB с
   очередью записи 8 GiB (`--conversation-cache-disk-mib 65536
   --conversation-cache-disk-queue-mib 8192`) в `/opt/models/cache` —
   отдельном rw-маунте при сохранении `/opt/models:/models:ro`.
5. **Контракт** — контекст `qwen4-35b-a3b-basalt` 1048576, вход
   text+image, tools и structured output без изменений; шов model-hooks
   тело Qwen4-запросов не правит.

## Последствия

- `/v1/models`: `context_length = 1048576`, input modalities
  `[text, image]`, `function_calling` и `vision` — true. Стартовый лог:
  `kv 0.1/10.6GiB cuda0 elastic slots=2 ceiling=1559552`,
  `slots 2 × up to 1048576 ctx`, `weights loaded, ctx=1048576 images=on`.
- Загрузка: `loaded 32.5GiB 9.9s cuda0=13.5GiB cuda1=12.9GiB ram=6.1GiB`;
  холодный старт — веса 6.8–9.9 c, полный до ~16 c (замер приёмки).
- Приёмка 2026-12-18 (тикет 05): два потока по 262 485 токенов
  одновременно — оба 200, prefill 9.7/10.3 c, TTFT 10.4/20.1 c; одиночный
  промпт 1 048 496 токенов — needle на глубине ~524k найден, prefill
  52.3 c (20.0k tok/s), decode 67.2 tok/s. Min free GPU1 721–734 MiB,
  GPU0 635–657 MiB, `MemAvailable` ≥ 23.63 GiB, VmSwap 0, swap без роста —
  красные линии соблюдены.
- Парковка: 6 сессий по 9 231 токену восстановлены из RAM за 8–11 мс;
  после `unload` и холодного старта — с диска (26.9–33.1 мс,
  `cached_tokens` 9 234–9 235), полного prefill нет. Дисковый ярус
  заполняется и внешним трафиком: на момент замера — 199 разговоров,
  63.81 GiB при бюджете 64 GiB.
- GPU1 теперь занята peer-частью basalt (~12.9 ГиБ): запас красной линии
  меньше, чем у однокарточного профиля (721–734 MiB против ~15 ГиБ). При
  изменении `--max-context` или `--max-running` запас проверять
  `--gpu-plan` до переключения.
- Дисковый ярус живёт в `/opt/models/cache` и переживает перезапуск
  движка, но резервной копией не является: файлы `<hex>-<hex>.bcs`
  вытесняются по бюджету.
- Таблица PLE остаётся IQ4_NL официального пака: Q8_0-вариант (пересчёт
  той же BF16-таблицы, поддерживаемый `convert.py --splice --ple-q q8_0`)
  не дал измеримого выигрыша качества (PPL 4.0158 → 4.0255, top-1 92.2 %,
  KL 3.8e−2 — уровень шума размещения экспертов), стоит +10.24 ГБ диска и
  −4–5 % декода на прозе. Перенос таблицы в RAM (`--ple-io ram`) выигрыша
  не даёт (скорость в пределах разброса, +9.8 GiB RAM и +1.3 c к старту),
  а Q8_0 в RAM закрывает RAM-ярус парковки; запуск остаётся на
  `--ple-io direct`. Замеры — `docs/research/0021`.
- Откат: `--kv int8` с `--max-context 677888` (или 524288 по цепочке
  тикета) либо полный возврат образа на пин `a942f4483074` и старый пак;
  пошагово — `docs/runbook-qwen4.md`.

## Дополнение 2026-12-18 (тикет 08): потолок вывода и sampling по гайду Qwen4

Официальные гайды (HF-карточка + Unsloth Usage Guide, значения совпадают):
reasoning ≤ 262144, final response ≤ 131072; thinking-sampling
1.0/0.95/20/0.0/0.0, non-thinking 0.7/0.80/20/0.0/1.5. Движок: в `cmd`
добавлен `--reasoning-budget-tokens 262144` — дефолтный потолок thinking
(явный бюджет запроса его переопределяет; при малом `max_tokens` движок
урежает thinking до остатка комнаты, строка лога `[server] thinking budget
N tokens, output cap M (answer-room auto)`). Серверного потолка
final-response в v0.8.0 нет (полный скан флагов: `--max-context`,
`--fit-max-tokens`, `--reasoning-budget-tokens`, `--answer-room`,
`--video-max-tokens`, `--mtp-max-t`) — потолок остаётся на стороне клиентов
(`max_tokens`). Реестр omp (обе записи basalt): `contextWindow: 1048576`,
`maxTokens: 393216` (262144 + 131072), sampling-наборы через
`compat.extraBody` / `compat.whenThinking.extraBody`. Oracle-проба шлюза
(2026-12-18): `top_k` и `top_p` проходят через bifrost до движка, `min_p`
шлюз стрипает (гайдовское значение 0.0 совпадает с дефолтом движка —
разницы нет); `temperature` и `presence_penalty` движок сверху не
ограничивает — невалидного значения для oracle нет, проходимость через
шлюз не проверена. hindsight подтверждён на
basalt в трёх скоупах (чек-лист тикета 08, конфиг не менялся).

## Ссылки

- Карта `qwen4-basalt-v080-peer`, тикеты 01–08 — в git-истории.
- Замеры — `docs/benchmarks.md`; таблица PLE (Q8_0 против IQ4_NL) —
  `docs/research/0021`; ранбук — `docs/runbook-qwen4.md`.