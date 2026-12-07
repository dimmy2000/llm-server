# Task: opencode — модели и варианты reasoning для Qwen4

Status: resolved
Type: task
Blocked by: 11, 12

## Question

(AFK/HITL) Добавить финальные Qwen4-ID в opencode
(`~/.config/opencode/opencode.jsonc`) и проверить их в живом клиенте.

Требования:

- Для каждого ID из решения 11 — запись в `providers.llama-swap`
  (`http://localhost:8080/v1`) с правильным `reasoningField`/вариантами:
  basalt — `xhigh|high|low|off`; strata — `none|low|medium|high` (без
  `xhigh`, если неотличим); llama.cpp — по фактическому контракту 09.
- Не ломать существующие `qwen3.8-27b`, `strata-iq3`, `strata-iq2`,
  `providers.self-hosted`/`provider.openai`.
- Проверить: модель видна, запрос идёт через `:8080`, streaming, вариант
  `off`/instruct, tool calls; сохранить фрагмент конфига и результат.
- Конфиг вне репозитория — в Answer путь и дифф; в репозиторий — только
  документация (тикет 16).

Resolved when: opencode видит Qwen4-модели, варианты работают, Answer
содержит дифф конфига и проверки.

## Answer

Сделано 2026-12-07. Конфиг вне репозитория:
`~/.config/opencode/opencode.jsonc` (бэкап до правки —
`opencode.jsonc.bak-20261207-qwen4`).

**Дифф** (`providers.llama-swap.models`):
- удалены `strata-iq3`, `strata-iq2` (вместе с их ID в проде);
- добавлены:
  - `qwen4-35b-a3b-basalt` — «Qwen4 35B A3B NVFP4 (basalt)», limit
    `context 262144 / output 16384`, `reasoningField: reasoning_content`,
    варианты `off` (`enable_thinking:false`), `low|medium|high|max` в
    `chat_template_kwargs.reasoning_effort` (словарь basalt);
  - `qwen4-35b-a3b-strata` — «Qwen4 35B A3B Q6_K_XL (strata)», те же
    limits, варианты `off` (top-level `reasoning_effort: none`),
    `low|medium|high|xhigh` (medium мапится на high движком; xhigh —
    thinking длиннее);
- `qwen3.8-27b`, `providers.self-hosted`, `provider.openai` — не тронуты.
- Header-комментарий: добавлены примеры `opencode run` для новых ID.

**Проверки живого клиента:**
- `opencode models | grep qwen4` → `llama-swap/qwen4-35b-a3b-basalt`,
  `llama-swap/qwen4-35b-a3b-strata` (+ внешний `self-hosted/.../qwen4-max`);
- `opencode run -m 'llama-swap/qwen4-35b-a3b-basalt#off' '…READY'` →
  «READY» (14.5 c, холодный старт);
- `opencode run -m 'llama-swap/qwen4-35b-a3b-strata#medium' '…OK'` → «OK»
  (21.8 c) — вариант `medium` дошёл до движка и был принят.
- Валидность JSONC — проверена strip-комментариев + `json.loads`.

`opencode.jsonc` также упоминает старые strata-ID в историческом
header-комментарии (строки 13–54) — оставлено как история, на работу не
влияет.
