# LLM Server

Docker-стек локального LLM-инференса: публичный вход `http://localhost:8080`
занимает шов `model-hooks` (ADR-0010), за ним — единый маршрутизатор llama-swap
(`127.0.0.1:8081`) с тремя взаимоисключающими движками-«детьми» в одном
контейнере роутера (образ `llm-server/router:v265-capy0.16.11-qwen4`) —
NInfer, basalt и Strata — на двух NVIDIA GPU по 16 ГиБ. Публичный контракт —
три model-ID: `qwen3.8-27b` (NInfer), `qwen4-35b-a3b-basalt` (basalt v0.8.0,
peer на двух картах) и `qwen4-35b-a3b-strata` (Strata 0.2.28, две карты).
Топология безпрофильная (ADR-0009): три прямые `cmd`-модели в одной
дефолтной exclusive-группе. Переключения как отдельного действия нет:
любой запрос к любому из трёх ID сам приводит систему в нужное состояние
(автоматический swap, ADR-0008); доступ строго последовательный — ровно
один бэкенд резидентен. Решения — ADR-0006 (роутер, контракт reasoning),
ADR-0008 (Strata сейчас) и ADR-0007 (superseded; первоисточник размеров и
контракта strata-ID), ADR-0009 (безпрофильная топология) и ADR-0010
(трансформ-шов `model-hooks` перед маршрутизатором); Qwen4-basalt —
ADR-0013.

## Language

**Маршрутизатор**:
llama-swap: процесс, который принимает запросы от шва на `127.0.0.1:8081`,
держит конфигурацию
публичных model-ID и запускает нужный движок как дочерний процесс. Один
контейнер (`llama-swap`, образ `llm-server/router:v265-capy0.16.11-qwen4` из
`router/Dockerfile`) с тремя движками внутри (NInfer, basalt, Strata).
_Avoid_: прокси, шлюз, бэкенд

**Шов**:
`model-hooks`: единственный владелец публичного `:8080`. Go-процесс перед
маршрутизатором: правит тело `POST /v1/*` к защищаемым model-ID
(`tool_choice`, `reasoning_effort`), нормализует транспортные
`Host`/`Origin` к loopback (NInfer 0.16.11+ отвечает `403` на не-loopback,
ADR-0010 «Дополнение 2026-12-04») и пересылает без изменений всё остальное —
GET, не-`/v1/*` (UI llama-swap), модели вне `models` (ADR-0010).
_Avoid_: прокси, middleware, firewall

**Движок**:
Программа, которая держит модель в VRAM и обрабатывает запросы: `ninfer-serve`,
`basalt serve`, `engine/strata` — все запускаются llama-swap как дочерние
процессы через `cmd` в роутер-контейнере. Strata стартует по запросу к
strata-ID и останавливается вытеснением или PowerOff в UI (ADR-0008).
Движки никогда не работают параллельно (дефолтная exclusive-группа,
последовательный доступ).
_Avoid_: runtime, бэкенд

**Публичный model-ID**:
Строка, которую клиент передаёт в поле `model` запроса и видит в `/v1/models`.
Ровно три — `qwen3.8-27b` (NInfer),
`qwen4-35b-a3b-basalt` и `qwen4-35b-a3b-strata` (ADR-0012); все три всегда в листинге
(ADR-0008), алиасов-режимов нет (ADR-0006).
`status: unloaded` в `/v1/models` — косметика llama-swap; правдивое состояние
— SSE `/api/events` или `/health` upstream-порта (профилей нет, ADR-0009).
Display-имя модели (поле `name` в конфиге llama-swap, видно в UI и
`/v1/models`) — `Qwen 3.8 27b NVFP4`, `Qwen4 35B A3B NVFP4 (basalt)`,
`Qwen4 35B A3B Q6_K_XL (strata)` — не путать с ID.

**Qwen4-35B-A3B**:
MoE-модель (35B/3B актив., 256 экспертов top-8, +engram 20B, MTP, Vision,
1M-контекст), запускается у нас в двух движках: basalt v0.8.0 (peer на двух
картах, NVFP4) и Strata 0.2.28 (две карты, GGUF Q6_K_XL). Контексты прода:
basalt — 1048576 (1M), Strata — 262144 (256K).
_Avoid_: Qwen3.8, strata-iq3/iq2

**basalt**:
движок Qwen4 в peer-режиме на двух картах (форк Strata, `jesdga95/basalt`,
тег `v0.8.0`): main — GPU0, peer — GPU1; пак `.basalt` NVFP4 (34.4 ГБ) с
PLE-таблицей внутри файла (чтение с SSD), `nvfp4` KV, два слота. Потолок
вывода по гайду Qwen4: reasoning 262144 (`--reasoning-budget-tokens`),
final response — на стороне клиентов (ADR-0013, дополнение).

**Strata 0.2.28**:
движок Qwen4 GGUF-пути (Unsloth trunk-view + pack + engram Q8_0), две карты
через `--layer-split auto`; RAM-гейт 20 GiB; `.strata`-паки — однокарточные
и в прод не идут.
_Avoid_: имя модели, идентификатор модели, роль

**Дефолт шаблона**:
Поведение голого запроса (без reasoning-полей): chat template v22.5 даёт
thinking on + effort `medium` без системной инструкции на NInfer
(`qwen3.8-27b`, `docs/research/0018`). Серверного мнения о reasoning нет —
режим задаёт клиент.
_Avoid_: instruct-режим, серверный режим

**Reasoning-контракт**:
Способ управления reasoning от клиента (проверен на NInfer): выключить
thinking — `chat_template_kwargs: {"enable_thinking": false}`; уровень —
`reasoning_effort` из `none|minimal|low|medium|high|xhigh|max|adaptive`
(top-level или в kwargs; NInfer сводит `high`/`max`/`adaptive` → `xhigh`,
`minimal` → `low`). Top-level `none` выключает thinking на NInfer.
Невалидное значение или число → `400` (NInfer, `invalid_template_option`).
Словарь Strata — своя четверка `off|low|high|xhigh` (`medium` → high).
_Avoid_: уровень reasoning, режим reasoning

**Безопасное подмножество**:
Набор полей запроса, работающих на NInfer и Strata (сводка 0013, таблица в
ADR-0006): sampling-поля в переносимых диапазонах (`top_k` не 0),
`reasoning_effort` из словаря движка (NInfer:
`none|minimal|low|medium|high|xhigh|max|adaptive`, Strata:
`off|low|high|xhigh`; число → `400`),
`chat_template_kwargs.{enable_thinking, preserve_thinking}` (bool). Вне
подмножества: `repetition_penalty` (стрипается llama-swap), `top_k: 0`,
NInfer-несовместимые фичи.
_Avoid_: общий словарь, контракт sampling

**Пресет sampling**:
Серверный дефолт сэмплирования, живущий в `cmd` движка: mode-aware пресет
NInfer (thinking `1.0/0.95/20/0/0`, non-thinking `0.7/0.80/20/0/1.5`),
пресет движка Strata, у basalt v0.8.0 дефолт движка — гайдовский
thinking-набор, non-thinking-набор — на стороне клиента. Поля запроса его
перекрывают. Серверный потолок reasoning 262144
(`--reasoning-budget-tokens`, ADR-0013, дополнение).
_Avoid_: режим сэмплирования, setParamsByID

**RAM-гейт**:
Проверка `MemAvailable` в лаунчере Strata (`router/strata/strata-launch.sh`)
перед стартом движка: нехватка → мгновенный отказ с причиной, без ретраев.
Пороги 46 ГиБ (iq3) / 36 ГиБ (iq2). Гейт исполняется уже после выгрузки
вытесненного бэкенда, поэтому видит реальные остатки RAM (ADR-0008).
_Avoid_: проверка памяти, порог

**Артефакт модели**:
Файл с весами в формате конкретного движка: `.ninfer` для NInfer, каталог
весов + expert-паки для Strata. Артефакт NInfer — единый файл, содержащий
текстовый транк, Vision, MTP и DFlash2-драфтер.
_Avoid_: веса, чекпоинт, модель

**Загрузка GPU**:
Доля физической VRAM, занятая моделью и KV-cache. На GPU1 (графическая
сессия) под пиковой нагрузкой должно оставаться не менее 512 MiB свободно
(красная линия).
_Avoid_: утилизация, utilization

**Полоса**:
Один одновременно активный запрос у движка (`--max-concurrency N` у NInfer,
`--max-running N` у basalt; у basalt v0.8.0 слотов два): decode у двух полос
идёт параллельно, но префиллы сериализуются. Число полос не равно числу
запросов — лишние встают в очередь движка.
_Avoid_: lane, конкурентный запрос
