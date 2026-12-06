# Task: contract-smoke Qwen4 на трёх движках (tools/vision/reasoning)

Status: open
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
