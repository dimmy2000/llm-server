# Чат-шаблон Qwen 3.8 для NInfer

`qwen38-fixed-v22.5.jinja` — переписанный шаблон из репозитория
`froggeric/Qwen-Fixed-Chat-Templates` (ветка `main`, коммит
`855bffc49448e299789730ff92c9b8d834d6cc14`, версия v22.5; лицензия
Apache-2.0). Локальная копия репозитория —
`/opt/models/Qwen-Fixed-Chat-Templates`. SHA-256 файла:
`e57684bae4156211a55473c5a63be976a405a37ab5be5ae0e5abf1df5349c4b2`.

Зачем он вместо родного `chat_templates/qwen3_8.jinja` из тарбола
capy-flash (описание и проверки — `docs/research/0018-fixed-chat-template.md`):

- дефолтный `reasoning_effort` — `medium` без инъекции инструкции в system,
  а не `xhigh`: голый запрос не сжигает бюджет рассуждением;
- исправлена «empty think»-проблема и дублирование `<think>` в истории,
  добавлена двухуровневая эскалация повторяющихся ошибок инструментов;
- history tool-calls принимает и mapping, и строку JSON-аргументов;
- сливаются ведущие `system`/`developer` и сохраняются в-content `<think>`;
- лимиты `max_tool_arg_chars` / `max_tool_response_chars` (по умолчанию 0).

Совместимость с NInfer v0.16.11 подтверждена live-проверками: structural
tool-calls, tool-history, `developer` и Responses `instructions`,
`continue_final_message`, все effort-алиасы и отказ невалидных значений,
префиксный KV-cache. Отличия от контракта: голый `qwen3.8-27b` даёт
thinking с effort `medium` без отдельной системной инструкции.

Обновление шаблона = замена файла здесь, новый `COPY` в `Dockerfile` и
`docker compose build llama-swap`.
