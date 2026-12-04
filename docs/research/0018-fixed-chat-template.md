# 0018. Чат-шаблон Qwen Fixed v22.5 на NInfer v0.16.11

Дата: 2026-12-04. Связь: карта
`/home/dimmy/projects/00 infra/.scratch/qwen38-toolcalls/map.md` (диагноз
и план исправления уже закрыты; эта заметка — отдельное усилие по снижению
агентских отказов, не переоткрытие карты).

## Вопрос

Поможет ли замена родного `chat_templates/qwen3_8.jinja` из тарбола capy-flash
на `froggeric/Qwen-Fixed-Chat-Templates` снизить проблемы общения с агентом —
и если да, какой вариант рабочий с нашим NInfer v0.16.11.

## Ответ

Да. Выбран **v22.5** (`chat_template.jinja` на `main`, коммит `855bffc`,
2026-09-04, SHA-256 `e57684ba…9c4b2`), внедрён как
`router/ninfer/qwen38-fixed-v22.5.jinja` и зашит в образ. Это самый свежий
вариант; он включает все правки v22–v22.4 и проходит собственный набор из
105 тестов апстрима. Более старые варианты (v21, v22.3, v22.4 в `archive/`)
не нужны — совместимость с NInfer подтверждена на живом движке.

### Что именно лечится

| Проблема | Родной шаблон NInfer | v22.5 |
|---|---|---|
| Бюджет ответа (F4 карты) | дефолт `xhigh` + инструкция в system; thinking съедает `max_tokens`, ответ пустой | дефолт `medium`, инструкция не инъецируется; `xhigh` доступен явным запросом |
| Empty-think в истории | `<think>\n</think>` даже при пустом reasoning; ассоциация пустого think с вызовом инструмента, premature abort | извлечение reasoning из `reasoning_content`/`thinking`/`reasoning` и из встроенных `<think>`; пустого think больше нет |
| Аргументы инструментов | `|items` по mapping; строковые JSON-аргументы истории ломают рендер | mapping и строка JSON рендерятся оба, с лимитом `max_tool_arg_chars` |
| Зацикливание на ошибке инструмента | нет | двухуровневая эскалация при 2+ подряд ошибках с структурными маркерами, с ограждением от ложных «error» в коде/грепе |
| System/developer | только первый system, остальные по позициям | ведущие `system`/`developer` сливаются, в-content `<|think_*|>` снимаются |
| KV-cache | сохраняется | сохраняется по умолчанию; рендер истории монотонный |

### Проверено живьём (`:8081`, прямой llama-swap)

- Простой запрос: 200, content + `reasoning_content`, без ошибок шаблона.
- Structural tool-call: `finish_reason=tool_calls`, корректные `name`/`arguments`.
- История с `assistant.tool_calls` + `role=tool`: 200; аргументы и tool_response
  рендерятся, модель отвечает по данным инструмента.
- Responses API с `instructions`: инструкция дошла до модели (reasoning упоминает её).
- `developer` и несколько ведущих `system`: 200.
- `continue_final_message`: 200, продолжение префилла (`Ответ: ` → `2`).
- Effort: `none|minimal|low|medium|high|xhigh|max|adaptive` → 200; `bogus` и
  число `7` → 400 с теми же сообщениями, что и до замены; `chat_template_kwargs`
  (`enable_thinking:false`, `preserve_thinking:false`, `reasoning_effort:none`)
  → 200.
- Префиксный KV: одинаковый промпт 5421 токен → второй запрос
  `cached_tokens=5417`, `cache_n=5417`.
- Голый ID: thinking 34 токена вместо длинного xhigh-рассуждения,
  content «Столицей Франции является **Париж**.»

Контракт API не изменился: три ID, `stripParams: repetition_penalty`,
aliases effort и отказ невалидных значений — всё на месте. Изменился только
дефолт голого `qwen3.8-27b`: thinking при `medium` без системной инструкции.
Документы (`README.md`, `CONTEXT.md`, `AGENTS.md`) приведены к этому дефолту.

## Риски и наблюдение

- Шаблон — от апстрима, не от NInfer: NInfer-специфичные правки
  (`continue_final_message`, tool-history без исходного user) проверены
  точечно, но не на долгом soak. При регрессе откат — вернуть в `cmd`
  `/opt/ninfer/chat_templates/qwen3_8.jinja` и перезапустить роутер.
- Каждая смена версии шаблона — новая точка калибровки: повторить сетку
  effort × бюджет из `router/model-hooks/README.md` и acceptance-тесты шва.
- F1/F2/F3 карты имеют причиной парсер и клиентский `tool_choice`, а не шаблон:
  шаблон снижает вероятность триггеров (пустой think, битая история,
  зацикливание), но не заменяет salvage-парсер v0.16.11 и шов ADR-0010.

## Воспроизведение

```bash
# образ с новым шаблоном
docker compose build llama-swap
docker compose up -d --force-recreate llama-swap   # config.yaml монтируется одним файлом

# smoke
curl -s localhost:8081/v1/chat/completions -H 'Content-Type: application/json' \
  -d '{"model":"qwen3.8-27b","messages":[{"role":"user","content":"1+1?"}],"max_tokens":64}'
```
