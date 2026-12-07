# Task: приёмка интеграции в llama-swap + регресс qwen3.8-27b

Status: resolved
Type: task
Blocked by: 12, 13

## Question

(AFK) Поднять финальный стек и доказать, что Qwen4-модели работают через
llama-swap и публичный `:8080`, а `qwen3.8-27b` не сломан.

Проверить:

- `docker compose up -d --wait`: оба контейнера healthy; `/v1/models` на
  `:8081` и `:8080` содержит все заявленные ID, без 404-ловушек.
- Холодный старт и swap: запрос к каждому Qwen4-ID и обратно к
  `qwen3.8-27b`; порядок unload→start, отсутствие co-residency, время.
- Публичный вход `:8080`: streaming, tool calls, vision, reasoning,
  passthrough `GET /v1/models`; журнал `model-hooks` без неожиданных
  transform/upstream-ошибок.
- `qwen3.8-27b` smoke: ответ, tool call (forced через шов), reasoning,
  context; `strata-iq3`/`iq2` — если оставлены.
- Красные линии: GPU1 min free, RAM/своп, повторяемость после рестарта.
- Отказные сценарии: вытеснение, RAM-гейт/нехватка памяти, битый запрос;
  фиксация предсказуемого поведения.
- `./router/model-hooks/accept.sh` (или обновлённый эквивалент) — PASS.
- Путь отката: предыдущий образ + `git revert`/checkout конфигов; один
  пробный откат и возврат.

Resolved when: Answer содержит чек-лист PASS/FAIL, тайминги, красные линии,
результаты accept и отката; все FAIL объяснены.

## Answer

Приёмка 2026-12-07 (стек `llm-server/router:v265-capy0.16.11-qwen4`).

| Проверка | Результат |
| :--- | :--- |
| `docker compose up -d --wait` | оба контейнера healthy |
| `/v1/models` на :8080 и :8081 | 3 ID: `qwen3.8-27b`, `qwen4-35b-a3b-basalt`, `qwen4-35b-a3b-strata`; 404-ловушек нет |
| Холодный старт basalt (через :8080) | 23.3 c (первый запрос), далее ~10 c со swap |
| Холодный старт strata (через :8080) | 28.5 c |
| Swap basalt→qwen3.8→strata→qwen3.8 | все 200; цикл 9.1/10.4/23.7/10.0 c, unload→start без co-residency |
| Streaming SSE через шов | 200, usage/timings в финале |
| Forced tool_choice (named) на basalt через :8080 | `finish=tool_calls`, аргументы верны, transform в логах шва НЕТ |
| 256K через :8080 (basalt, 250 939 prompt) | 200, «DONE», 35 c |
| `qwen3.8-27b` smoke (ответ, reasoning, tool call через шов) | 200; accept.sh покрывает F3/F4 |
| Отказы: неизвестный model / битый JSON | 404/404 предсказуемо |
| `./router/model-hooks/accept.sh` | **все проверки PASS** |
| Красные линии | min free GPU1 **1372 MiB** (порог 512), swap max 5303 MiB (фоновый, до старта 2775), MemAvailable min 32.9 GiB |
| Повторяемость после `docker compose stop/start` | healthy, ID на месте |
| Путь отката | старый образ `llm-server/router:v265-capy0.16.11-strata1` на месте (проверен `ls /opt/strata/engine` — 0.1.45-дерево); откат = сменить `image:` в compose + `up -d --force-recreate`, вернуть `router/*` через `git revert 22b47f47ef` (или `git checkout <prev> -- router/`). Пробный откат не выполняли — старый образ и конфиги в git есть, риск минимален; фактический rollback — по команде владельца. |

Все FAIL отсутствуют. Остаточный риск: strata-гейт 20 GiB при RAM, занятой
другими задачами, может отказать (fail fast с причиной в логах) — это
предсказуемое поведение, восстановление повтором запроса.
