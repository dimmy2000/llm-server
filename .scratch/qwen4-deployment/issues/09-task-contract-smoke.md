# Task: contract-smoke Qwen4 на трёх движках (tools/vision/reasoning)

Status: resolved
Type: task
Blocked by: 04

## Question

(AFK) Снять матрицу фактического API-контракта Qwen4 на basalt, strata и
llama.cpp — что нужно знать шву `model-hooks` и клиентам.

Проверить на каждом движке (standalone, короткие запросы):

- `/v1/models`: какие ID отдаются, поле `model` в ответе.
- `chat/completions`: non-stream и stream, `usage`, `timings`,
  `finish_reason`, SSE-формат.
- Reasoning: словарь (`xhigh|high|low|off`, `none|low|medium|high`?),
  top-level vs `chat_template_kwargs`, выключение thinking, невалидное
  значение (400/500?).
- Tools: `tool_choice: auto`, `required`, именованная функция; streaming
  tool calls; structured output (`response_format`) отдельно и вместе с
  tools; ошибки.
- Vision: картинка через `image_url`, ответ; нужен ли отдельный проектор.
- Ошибки: неизвестное поле, `repetition_penalty`, лишние параметры —
  стрипаются/400/игнорируются.
- Всё записать в таблицу «движок × возможность × результат», с curl-
  командами и сырцами.

Resolved when: Answer содержит матрицу и вывод «какие модели/правила должен
знать `model-hooks`, что можно не трогать»; findings пригодны для тикета 13.

## Answer

Матрица снята на живых standalone-инстансах 2026-12-07. Сырцы:
`harness/assets/run-basalt/contract/`, `run-strata-gguf-q4/contract/`,
`contract-llamacpp/`.

| Возможность | basalt `qwen4-basalt` | Strata 0.2.28 GGUF `qwen4-strata-gguf-q4` | llama.cpp `llama-qwen4-ud-q4` |
| :--- | :--- | :--- | :--- |
| `/v1/models` id | alias, `owned_by: basalt` | `model_name` конфига, `owned_by: strata` | alias (без `-a` — полный путь), `owned_by: llamacpp` |
| `model` в ответе | alias | `svc.model` (alias) | alias |
| non-stream usage/timings | да | да (`prompt_per_second` и пр.) | да |
| stream + `include_usage` | да (usage + timings в финале) | да | да |
| reasoning словарь | `none, low, medium, high, max` (`xhigh`=max; `off`=none; `medium` ок) | `off, low, high, xhigh` (нет `medium`!) | `low, high, xhigh` (`medium` → 400; `none` → off) |
| `reasoning_effort` число | 400 | 400 | **200, игнорируется** (читается как строка) |
| `chat_template_kwargs.reasoning_effort:"off"` | 200 (off) | 200 (off) | **500** (#33743); обход — top-level `none` |
| `chat_template_kwargs.enable_thinking:false` | 200 | 200 | 200 |
| tool_choice auto/required/named | все 200, tool_calls | все 200, tool_calls | все 200, tool_calls (forced реально исполняется) |
| streaming tool calls | да | да | да (7 дельт) |
| `response_format` json_schema | 200 | 200 | 200 |
| structured + tools | **200** (tools) | **200** (tools) | **400** «Cannot use response_format with tools» |
| vision `image_url` | 200 («Red») | 400 (без `--vision`; нужен `strata-vision`) | 200 («red») |
| `repetition_penalty` | 200 (игнор) | 200 (игнор) | 200 (игнор) |
| неизвестное поле | 200 (игнор) | 200 (игнор) | 200 (игнор) |
| `logit_bias` | **400** | 200 (игнор) | 200 (игнор) |

**Вывод для `model-hooks`:**
- **F3 (forced `tool_choice` → auto) Qwen4-движкам НЕ нужна**: все три
  исполняют `required` и именованный вызов корректно (basalt и strata —
  через свой парсер, llama.cpp — Qwen3-Coder parser). Добавлять их в
  `models` шва не нужно.
- **F4 (даунгрейд effort по бюджету) не нужен**: у basalt/strata/llama.cpp
  thinking-бюджет — словарь шаблона, а не серверный потолок; но есть
  per-engine словари (см. таблицу) — клиентские ID должны давать только
  допустимые значения. `medium` у Strata-0.2.28 **мапится** на high
  (200), у llama.cpp — 400, у basalt — валиден.
- **Несовместимость**: structured+tools → 400 у llama.cpp; клиентские
  правила (не для шва, а для opencode/ADR): не слать оба поля вместе на
  `llama-*` ID; vision у strata-ID требует `--vision` + `strata-vision`.
- **Шов может не трогать тело Qwen4-запросов вообще** (кроме уже общей
  Host/Origin-нормализации). `repetition_penalty` стрипать не нужно —
  все три движка его игнорируют.
- Поля `model` в ответе — всегда alias, llama-swap его не переписывает
  (совпадает с текущим контрактом strata-ID).
