# 0020. Прозрачность bifrost v2.7.0 для tool-calls (код + live read-only)

Источники: исходники `maximhq/bifrost` @ тег `transports/v2.7.0` (= commit `d979e72f205e5ae445002af5cd60d37ee09d22da`, клон `/tmp/bifrost-src`, путь `transports/bifrost-http` + `core` + `plugins/logging` + `framework/streaming`); CH `bifrost.logs` на nas (запросы Q1–Q12, даты/значения ниже); `config.db` на nas (read-only sqlite); локальные 400-захваты `~/.omp/logs/http-400-requests/`; `docker exec ... date` (CH/bifrost/llama-swap контейнеры).

## Вердикт

**bifrost прозрачен к tool-calls на смысловом уровне, но НЕ byte-прозрачен** (факт (код) + факт (CH)).

- Дельты `tool_calls` (index/id/type/function.name/arguments, custom-вызовы) проходят через шлюз **без изменений**: каждый SSE-фрейм парсится в типизированный struct `BifrostChatResponse` и ресериализуется; struct полностью покрывает поля tool-call (никаких имён/аргументов не переписывается, не дропится). Проверено live: для одного и того же запроса CH `raw_request` (тело, ушедшее в NInfer) и 400-захват omp (тело, ушедшее в bifrost) идентичны по `messages`, `tools`, `tool_choice`, `max_completion_tokens` (Q5).
- Тело запроса меняется за пределами auth/routing/logging в **трёх** местах: (1) `llama/qwen3.8-27b` → `qwen3.8-27b` (strip префикса провайдера); (2) принудительно добавляется `stream_options:{"include_usage":true}`; (3) **`reasoning_effort: "max"` → `"xhigh"`** — нормализация capability-ladder'а (см. п.1.3; это единственное изменение с семантическим эффектом — бюджет thinking, релевантно F4).
- Клинент-видимый стрим: фреймы ресериализованы (у NInfer-фреймов пропадают его собственные поля вне struct — например `timings`; в каждый фрейм добавляется объект `extra_fields`; финальный фрейм с `finish_reason`+usage **синтезируется bifrost**, а usage-фрейм upstream не досылается); tool-calls в них — нетронутые.
- Ошибки upstream (F3): текст/type/code/param NInfer **дословно** доходят до клиента, но в обёртке `BifrostError` bifrost (`is_bifrost_error`, `status_code`, `extra_fields`), HTTP-статус = upstream (400→400).
- Лог-путь (parsed-колонки) **не влияет на клиент**: assembled-сообщение строится из тех же чанков, CH-запись асинхронна. Пустые parsed-колонки при tool_calls в `raw_response` — артефакт логирования старой версии (см. п.2), не влияет на клиента.
- Прямой путь (b) (llama.cpp 127.0.0.1:8080) в `bifrost.logs` **не попадает** — ни архитектурно, ни эмпирически (п.5).
- Таймзона отображаемого `timestamp` в CH — **UTC** (не MSK как утверждает навык); код + live-сверка (п.5.2).

## 1. Путь запроса/ответа (вопрос 1)

### 1.1 Не byte-пасsthrough: parse → re-serialize

**Факт (код):** стрим `POST /v1/chat/completions` (stream=true) обрабатывается так:

1. Тело запроса парсится в типизированный struct `ChatRequest` с known-fields + `ExtraParams` (остаточные поля сохраняются в `ExtraParams` и досылаются upstream): `transports/bifrost-http/handlers/inference.go:1178` (`prepareChatCompletionRequest`), `:70` (`prepareRequest`), `:791` (`extractExtraParams`).
2. Выходит через core-провайдер `openai` (у нас — custom-провайдер `base_provider_type: openai`, см. п.4): `core/providers/openai/openai.go:1233` (`ChatCompletionStream`) → `:1275` (`HandleOpenAIChatCompletionStreaming`).
3. Каждой SSE-строке `data:` в upstream-стриме — по-event декод в `schemas.BifrostChatResponse`: `core/providers/openai/openai.go:1631` (`sonic.UnmarshalString(jsonData, &response)`).
4. Чанк досылается клиенту только если delta несёт payload; в условие входит `len(Delta.ToolCalls) > 0`: `core/providers/openai/openai.go:1869-1891` (строка 1889 — `len(choice.ChatStreamResponseChoice.Delta.ToolCalls) > 0`).
5. Клиенту чанк уезжает **ресериализованным**: `chunkJSON, err := sonic.Marshal(chunk)` — `transports/bifrost-http/handlers/inference.go:2576`; `BifrostStreamChunk.MarshalJSON` маршалует ровно вложенный struct (`BifrostChatResponse`): `core/schemas/bifrost.go:2286-2307`. SSE-фрейминг `data: <json>\n\n` / `data: [DONE]\n\n`: `transports/bifrost-http/lib/streamreader.go:123-152`.

Следствия (факт (код)):
- Поля upstream-фрейма, отсутствующие в struct, **отбрасываются** у клиента (у NInfer — объект `timings` в usage-фрейме и пр.). В CH они сохраняются только в audit-колонке `raw_response` (п.2).
- В каждый клиент-фрейм добавляется `extra_fields` (request_type, routing_info, latency, chunk_index, ...) — `BifrostResponseExtraFields` без `omitempty` на request_type/routing_info/latency/chunk_index: `core/schemas/bifrost.go:2096-2130`. Режим переноса в заголовки (`extra_fields_placement: headers`) НЕ включён: `extra_fields_placement = body` в config.db (Q8) → `ExtraFieldsInHeaders` false по умолчанию: `transports/bifrost-http/lib/ctx.go:218-224`.
- `raw_request`/`raw_response` из `ExtraFields` **не уходят клиенту** при `store_raw_request_response` (у нас включено): `applyRawCaptureSignals` → `dropReq/dropResp=true` → `BuildClientStreamChunk` копирует чанк и обнуляет только raw-поля: `core/bifrost.go:8269-8306`, `core/providers/utils/utils.go:3752-3810`.
- Usage-фреймы upstream (`choices: []`) **не пересылаются**: usage аккумулируется (`openai.go:1780-1820`) и уходит в синтезированном терминальном чанке; фрейм `finish_reason` с пустым delta тоже не пересылается как контент — `openai.go:1869-1891` (условие не срабатывает на пустом delta). Терминальный чанк создаётся `CreateBifrostChatCompletionChunkResponse(messageID, usage, finalFinishReason, ...)`: `openai.go:1970` + `core/providers/utils/utils.go:4708-4734` (choices[0].delta = {}, finish_reason, usage). Если finish_reason пришёл в том же фрейме, что и последний контент-чанк (`forwardedTerminalFinishReason`, `openai.go:1873`), в синтезе finish_reason=null.
- Heartbeat: SSE-коммент-строки каждую ~1с в idle-окнах (`DefaultSSEHeartbeatInterval = time.Second`, `transports/bifrost-http/lib/streamreader.go:244`; включается в `handleStreamingResponse`, `inference.go:2414` `StartSSEHeartbeat`). Для OpenAI-совместимых парсеров комменты инертны.
- Large-payload byte-пасsthrough стрима (`SetupStreamingPassthrough`, `core/providers/utils/largeresponse.go:363-368`) активен только в `LargePayloadMode`; live-строк с `is_large_payload_request/response=true` у qwen3.8-27b 12-03 нет (Q10: все `false`) → путь parse/re-serialize.

### 1.2 Non-stream

**Факт (код):** `stream=false` → `h.client.ChatCompletionRequest` → `SendJSON(ctx, resp.WithPreservedUsage())`: `transports/bifrost-http/handlers/inference.go:1241-1257`. Ответ парсится в `BifrostChatResponse` целиком (tool_calls — `ChatNonStreamResponseChoice.Message.ToolCalls`, `core/schemas/chatcompletions.go:1874-1883`) и ресериализуется; те же последствия по неизвестным полям. В наших данных chat-запросы omp всегда `stream=true` (все live-строки `stream=1`).

### 1.3 Преобразования тела запроса

**Факт (код):** `ToOpenAIChatRequest` (`core/providers/openai/chat.go:37-130`):
- `max_tokens` → `max_completion_tokens` (если пришёл legacy `max_tokens`; `inference.go:1196-1207`); кламп `max_completion_tokens < MinMaxCompletionTokens` вверх (chat.go:88). Омп шлёт сразу `max_completion_tokens` → не трогается.
- `tool_choice`: форс-выбор дропится ТОЛЬКО если модель не поддерживает forced choice по capability (chat.go:94-96). Для `qwen3.8-27b` (модели нет в каталоге — `config_models` пуст, datasheet-override 0, Q8) fallback `DefaultSupportsForcedToolChoice = true` (кроме Fable5.1/Opus5.5+, `core/schemas/utils.go:2717-2720`; `modelcaps.go:386-392`) → **tool_choice досылается как есть** (эмпирика: Q5 — `tool_choice` идентичен в CH `raw_request`). Это и есть причина, почему NInfer получил и отверг forced `tool_choice` (F3).
- `any` → `required` маппинг (chat.go:98-105) — к нам не относится (omp шлёт `{type:function, function:{name:...}}`).
- `tools`: нормализация serializations параметров для prompt-caching (chat.go:107-125) — только внутренняя канонизация JSON, имена и схема не меняются; эмпирика Q5: `tools` байт-идентичны до/после.
- **`reasoning_effort`:** `normalizeReasoningEffort(caps)` (chat.go:176, 334, 358-384) → `caps.NormalizeReasoningEffort(effort, defaultEffortControl(provider, model))` (`core/providers/openai/utils.go:198-204`). Для custom OpenAI-compatible провайдера `includeXHighInDefaultLadder = true` (utils.go:180-196, case `default:`), `acceptsMaxEffort("qwen3.8-27b") = false` (utils.go:271-276) → ladder = [low, medium, high, xhigh]; `"max"` (ранг 5 в `effortLadder`, `core/schemas/modelcapsreasoning.go:38-44`) снапится на ближайший ранг = **`xhigh`** (Normalize, `modelcapsreasoning.go:152-194`).
  **Факт (live):** 400-захват omp (1796323489395) шлёт `reasoning_effort:"max"`; CH `raw_request` той же строки (id `75ba5913-…`) — `"reasoning_effort":"xhigh"` (Q5). Вторая независимая строка (9f30c288) — тоже `xhigh` (Q9).
- `stream_options.include_usage=true` форсируется в upstream-тело: `openai.go:610` (и `:1343`).
- Сообщения: `ConvertBifrostMessagesToOpenAIMessages` (utils.go:335-410) — assistant `tool_calls` передаются как есть (кроме стрип thought-сигнатур из ID длиннее 64 символов — NInfer-ID `call_…` короткие, не трогаются); tool-сообщения: только текст, `is_error` стрипается. Эмпирика Q5: `messages` идентичны.

### 1.4 Поведение на обрыв стрима / таймауты (вопрос 3, часть 2)

**Факт (код):**
- Обрыв upstream **до первого фрейма** (соединение/HTTP-ошибка/error-фрейм первым): ретраи до 3 (п.4) — клиенту виден только финальный исход (заголовки SSE ставятся только после успешного `getStream()`, `inference.go:2361-2370`; first-chunk error ловится `CheckFirstStreamChunkForError`, `core/bifrost.go:7776-7796`).
- Обрыв **в середине** (после первого валидного чанка): ретраев нет — клиенту уже идут чанки. Upstream закрыл соединение без `[DONE]`/finish_reason → `SendStreamTruncatedError` (`openai.go:1938`; `core/providers/utils/utils.go:4675-4698`, статус 502-class, `IsBifrostError`-семантика upstream-connection) — уходит клиенту как SSE `data:`-фрейм с BifrostError-JSON (у chat-стрима `includeEventType=false`, `inference.go:2529-2550`), `[DONE]` **не** досылается (`sawErrorChunk`, `inference.go:2626-2640`). Итог: клиент видит частичные tool-дельты + error-фрейм. Idle-timeout 60s (`stream_idle_timeout_in_seconds`, config.db) → то же поведение через `ErrStreamIdleTimeout`.
- Отключение клиента: `cancel()` по write-сбою (`inference.go:2590-2597`), upstream-стрим отменяется; CH-строка `status=cancelled` с `error_details: {"is_bifrost_error":false,"status_code":499,"error":{"type":"request_cancelled",...}}` (пример live: строка 15302119, Q3).

## 2. Parsed-колонки логов (вопрос 2)

**Механизм (факт (код)):**
- `output_message` / `tool_calls` / `tool_call_names` заполняются в PostLLMHook лог-плагина **из assembled-сообщения**: `BuildChatMessageFromChunks` (`framework/streaming/chat.go:174-380` — аккумулирует delta по `ChunkIndex`, tool-вызовы по `index`: id/type/name из первого дельта, `arguments` — конкатенация всех дельт-аргументов) → `streamResponse.Data.OutputMessage` → `applyStreamingOutputToEntry` (`plugins/logging/operations.go:440-520`) → `collectToolCalls` + `applyToolCallsToEntry` (`plugins/logging/toolcalls.go`: names всегда, payload — по content-политике).
- `raw_response`/`raw_request` — **аудит-копия**: провайдерный SSE-цикл кадит raw-фреймы (`queueRawFrame/drainPendingRawFrames`, `openai.go:1470-1500`) и прилепляет к чанкам (`openai.go:1877-1879`, `:1984-1990`); в лог их кладёт `applyStreamingOutputToEntry` при `shouldStoreRaw` (operations.go:488-505). Включение — `store_raw_request_response=1` у провайдера `llama` (Q7). Raw-поля при этом обрезаются из клиент-копий чанков (п.1.1).
- Влияние на клиент: PostLLMHook вызывается синхронно на каждый чанк **до** `GateSendChunk` (`ProcessAndSendResponse`, `core/providers/utils/utils.go:3945-4010`), но по чанку — только in-memory операции (Load/accumulate); запись в CH — `storeOrEnqueueEntry` (очередь writer'а) в терминальном состоянии потока. Блокирующих синхронных CH-записей на пути чанков нет (факт (код) + оценка: стоимость hook'а — микросекунды, не подтверждалось бенчмарком).

**Факт (CH) — артефакт, не клиент-эффект.** Заполняемость parsed-колонок по «структурным» строкам (raw_response содержит `"tool_calls":[`, проверка через `match()` — `LIKE '%"tool_calls":%['` в CH 26.11 молчит на `[`, Q11):
- Весь период (2026-06-21 → 2026-12-03): 29 303 строк; 19 109 со структурными tool_calls в raw; parsed `tool_calls` заполнен в 679–685 строках — **все только с 2026-12-03 06:22:52.854** (первая заполненная строка = 9f30c288, Q4/Q12).
- 2026-06-21 → 2026-12-02 10:06:16 UTC: **18 430** структурных строк с пустыми parsed-колонками (18 401 — `stream=1, success, stop_reason=tool_calls`). Цифра «6 539 строк/мес» из retain-evidence — та же явная в ноябре по loose-определению `LIKE '%tool_calls%'` (november: 5 464 loose / 5 158 структурных, Q12; разница с 6 539 — определение окна/момент выборки).
- Контур: с 12-03 06:22 UTC (развёртывание v2.7.0 + CH-store, карта `bifrost-clickhouse`) заполняются 685/685 структурных строк qwen3.8-27b за 12-03.
- Вывод: пустые parsed-колонки — **ограничение логирования старой версии** (assembly не попадала в лог-запись), не влияет на клиент; для форензики доверять только `raw_response`/`raw_request` (методология retain-evidence — корректна).

## 3. Трансляция ошибок (вопрос 3, часть 1; F3)

**Факт (код):** upstream 4xx/5xx → `ParseOpenAIError` (`core/providers/openai/errors.go:135-171`) парсит тело ошибки upstream в `BifrostError`, сохраняя **дословно** `error.{message,type,code,param}` + upstream-статус (`HandleProviderAPIError`). Клиенту — `SendBifrostError` (`transports/bifrost-http/handlers/utils.go:288-337`): HTTP-статус = `EffectiveHTTPStatus()` = upstream-статус (`core/schemas/bifrost.go:2352-2368`), тело = JSON `BifrostError` (`is_bifrost_error`, `status_code`, `error{...}`, `extra_fields.routing_info`); санитайзер прячет детали только при stack-trace/SQL-паттернах (`lib/errorsanitizer.go:14-85`). В strim-ошибках в `data:`-фрейме (п.1.4).

**Факт (live) — сверка F3 (захват 12-03 21:44 MSK ↔ CH-строка `75ba5913-2606-4ded-baec-e1918d36130b`, 18:44:49.352 UTC):**
- `raw_response` (тело NInfer, как вернул upstream): `{"error":{"code":"tool_choice_not_supported","message":"tool_choice for function 'respond' requires that exact function to be called, which NInfer cannot guarantee","param":"tool_choice","type":"invalid_request_error"}}` — **оригинал NInfer, без изменений**.
- `error_details` (то, что ушло клиенту): `{"is_bifrost_error":false,"status_code":400,"error":{"type":"invalid_request_error","code":"tool_choice_not_supported","message":"…NInfer cannot guarantee","param":"tool_choice"},"extra_fields":{"routing_info":{"provider":"llama","model":"qwen3.8-27b",...}}}` — **обёртка bifrost**, поля ошибки 1:1.
- Тело запроса до/после (omp-захват vs CH `raw_request`, Q5): `messages` и `tools` идентичны; `tool_choice` идентичен (`{"type":"function","function":{"name":"respond"}}`); `model` `llama/qwen3.8-27b`→`qwen3.8-27b`; `max_completion_tokens:3000` нетронут; `stream_options.include_usage:true` (добавлено/подтверждено); `reasoning_effort:"max"`→`"xhigh"`.
- Итог по F3: 400 — **ошибка NInfer** (текст/тип/код/параметр — оригинал), доставленная в bifrost-обёртке; bifrost НЕ отфильтровал forced `tool_choice` (capability fallback = поддерживается, п.1.3).

## 4. Провайдер `llama` (вопрос 4)

**Факт (live-read-only), config.db на nas** (`/mnt/data/bifrost/data/config.db`, read-only; секреты — только имена):
- `config_providers` (id=1, name=`llama`, updated_at 2026-12-02 10:42:52 UTC):
  - `network_config_json`: `base_url: http://192.168.17.99:8080` (= LAN-IP dimmy-server, `hostname -I`; контейнер `llama-swap` c NInfer; NInfer-лог подтверждает источник `192.168.17.69` (nas)), `default_request_timeout_in_seconds: 300`, `max_retries: 3`, `retry_backoff_initial: 100` (ms), `retry_backoff_max: 5000` (ms), `stream_idle_timeout_in_seconds: 60`, `max_conns_per_host: 20`, `allow_private_network: true`. **Без extra_headers** (no auth).
  - `custom_provider_config_json`: `base_provider_type: "openai"`, `is_key_less: true` (auth-заголовка в upstream нет), `does_not_send_done_marker: false` (NInfer шлёт `[DONE]`), `wait_for_usage: false`, `allowed_requests.passthrough/passthrough_stream: false` (byte-пасsthrough эндпоинты выключены), chat/stream/responses/count_tokens включены.
  - `store_raw_request_response = 1` (поэтому в CH заполнены `raw_request`/`raw_response`).
  - `concurrency_buffer_json`: concurrency 100, buffer 500.
- `config_client` (id=4): `enable_logging: 1`, `disable_content_logging: 0`, `extra_fields_placement: body`, `max_request_body_size_mb: 100`, `allowed_origins_json: ["*"]`, `enforce_auth_on_inference: 0`, `required_headers_json: []`.
- `config_models` пуст, `governance_datasheet_overrides`/`governance_model_configs`/`feature_flags` пусты → у `llama/qwen3.8-27b` **нет capability-данных** (все fallback'ы по умолчанию: forced tool_choice — «поддерживается», effort-ladder [low,medium,high,xhigh]).
- Ретраи live: с 12-01 72 строки с `number_of_retries>0` (макс 3), каждая = одна строка (ретраи до первого чанка, п.1.4): Q11.

## 5. Что логируется в CH и таймзона (вопрос 5)

### 5.1 Прямой путь (b) не в CH

- **Факт (архитектура):** `bifrost.logs` пишется только лог-плагинами bifrost (`plugins/logging`) для запросов, обработанных bifrost; прямой путь (b) `omp → 127.0.0.1:8080` bifrost не касает.
- **Факт (CH):** окно F2 (12-03 18:25–18:27 UTC, NInfer req#101, output 18 427 токенов, сессия 01a23d13, путь llama.cpp) — в CH строк 18:25–18:28 НЕТ; ближайшая строка 18:28:13.898 — это F4-запрос req#105 (`stop_reason=length`, Q4/Q6). Последние 30 минут (в момент выборки) — все строки из одной чужой omp-сессии пути (a); текущая сессия этой карты (путь b) при активной работе в CH не появляется (Q6). `client_ip` во всех строках NULL (туннель не пробрасывает исходный IP).
- Вывод для фореники: отсутствие F2.1 в CH — объяснено путём (b), а не потерей логирования.

### 5.2 Таймзона `timestamp`

- **Факт (код):** лог-запись создаётся с `createdTimestamp := time.Now().UTC()` → `Timestamp: createdTimestamp` (`plugins/logging/main.go:2038, 2141`; аналогично error-строки `:2298`). `created_at` — то же время.
- **Факт (live):** контейнеры `clickhouse` и `bifrost` на nas отображают UTC (`docker exec … date` → 20:46 UTC при 23:46 MSK на хостах; хосты nas и dimmy-server — Europe/Moscow); контейнер `llama-swap` (NInfer-лог) — тоже UTC.
- **Факт (live-сверка):** F3-строка CH `18:44:49.352` ↔ omp-захват 21:44:49.395 (часовые пояса клиента MSK) — ровно 3ч; F4: CH `18:28:13.898` ↔ NInfer req#105 в UTC-логе (карта F4, совпадение до 5 мс).
- Вывод: отображаемый `timestamp` = **UTC**. Утверждение навыка `bifrost-ch-log-queries` «серверное время MSK» — **неверно** (значения пишутся `time.Now().UTC()`; отображение TSV в контейнере CH тоже UTC). Для фореники «с 11-01» (локальный MSK-день): в CH это `timestamp >= '2026-10-31 21:00'` (первые 3 часа MSK-дня 11-01 не попадают в окно `'2026-11-01'` UTC); окно retain-evidence (`>= '2026-11-01'`) на ~3ч сдвинуто вправо на старте и на 3ч раньше по факту конца дня. Погрешность границ ~3ч, содержательные выводы (0 структурных retain-вызовов, отсутствие строк 11-01→11-18) от этого не меняются.

## Итоговая таблица «что bifrost делает с tool-calls»

| Слой | Что | Влияние на tool-calls |
|---|---|---|
| Запрос | strip `llama/` префикса модели | нет (маршрутизация) |
| Запрос | `stream_options.include_usage=true` | нет |
| Запрос | `reasoning_effort max→xhigh` | **да, косвенно** — budget thinking (F4-связь), не перенос tool-calls |
| Запрос | tools/tool_choice/messages | нет (проверено 1:1, Q5) |
| Ответ-стрим | пересериализация фреймов (структура struct) | нет: поля tool_calls покрыты, дельты досылаются; дропаются только неизвестные upstream-поля (timings) |
| Ответ-стрим | +`extra_fields` в каждый фрейм | нет (аддитив) |
| Ответ-стрим | синтез терминального чанка (finish_reason+usage); usage-фрейм не досылается | нет (OpenAI-совместимо) |
| Ответ-стрим | SSE-коммент-heartbeat 1с | нет |
| Ошибки | obёртка BifrostError, поля 1:1, статус upstream | F3 — ошибка NInfer, текст дошёл дословно |
| Ретраи | ≤3, только до первого чанка | дублей/обрывов дельт от ретраев нет |
| Обрыв mid-stream | partial + error-фрейм, без `[DONE]` | частичные tool-дельты + ошибка — деградация только при сбое upstream/сети (не трансформация bifrost) |
| Логи | parsed-колонки из assembly; raw — аудит | на клиента не влияют; исторические пустые колонки = артефакт версии до 12-03 06:22 UTC |

**Условие, при котором bifrost «деградирует tool-calls»:** нет в штатном трансформировании. Единственные деградирующие сценарии — (а) обрыв upstream/сети mid-stream → клиент получает незавершённые tool-дельты + error-фрейм (признаки: CH `status=error`, `stop_reason=error`, `error_details` 502-class/timeout); (б) `reasoning_effort: max→xhigh` — снижает requested thinking-budget (не перенос, а семантика запроса); (в) hypothetical: upstream-фрейм с tool-дельтой в форме, не покрываемой struct'ом (не наблюдалось; NInfer-формат `delta.tool_calls:[{index,type,id,function{name,arguments}}]` покрывается полностью, Q9).
