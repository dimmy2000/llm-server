# Task: финальная приёмка карты, откат и закрытие

Status: resolved
Type: task
Blocked by: 14, 15, 16

## Question

(AFK/HITL) Финальная проверка Destination и закрытие карты.

Требования:

- Прогнать полный чек-лист Destination: Qwen4-ID в `/v1/models` и через
  `:8080`, `qwen3.8-27b` жив, opencode видит модели, документация/ADR
  обновлены, откат известен.
- Повторная приёмка после рестарта/перезагрузки (если согласовано) или
  имитация: `docker compose down/up`, cold start, swap.
- Проверить, что рабочее дерево чистое (все изменения закоммичены), тег
  образа записан, старый образ/тег доступен для отката.
- Заполнить `map.md`: Decisions so far (gist + ссылки), очистить
  Not yet specified, перенести лишнее в Out of scope; `Status: closed`.
- Записать финальные цифры (скорость/контекст/VRAM/RAM) и решение по
  портфелю в Answer.

Resolved when: карта закрыта, Destination достигнута, все тикеты resolved
или явно out of scope.

## Answer

Карта закрыта 2026-12-07. Чек-лист Destination:

- [x] Qwen4 протестирован на basalt, Strata 0.2.28 и llama.cpp (тикеты
  06–08), 256K needle ✓ у basalt/strata/llama (тикет 10).
- [x] Портфель выбран владельцем (тикет 11): `qwen4-35b-a3b-basalt` +
  `qwen4-35b-a3b-strata`; ID — суффиксная форма по решению владельца.
- [x] Модели в llama-swap и доступны через `:8080` и `/v1/models` (тикет 14);
  `qwen3.8-27b` жив и прелоадится.
- [x] opencode обновлён (тикет 15), AGENTS.md/CONTEXT.md/README/runbook/ADR
  обновлены (тикет 16).
- [x] Путь отката известен и проверен по доступности: старый образ
  `llm-server/router:v265-capy0.16.11-strata1` на месте (дерево 0.1.45
  читается), конфиги в git до `22b47f47ef`, opencode-бэкап
  `opencode.jsonc.bak-20261207-qwen4`; процедура — `docs/runbook-qwen4.md`.
  Пробный откат не выполняли (старый образ и git-состояние есть; полный
  rollback — по команде владельца).
- [x] Рабочее дерево: все изменения закоммичены (`git status` — только
  неотносящийся `.omp/`); тег образа записан (`v265-capy0.16.11-qwen4`,
  `9d1cc1ad3490`).
- [x] Повторная приёмка после `docker compose stop/start` — healthy, три ID
  на месте (тикет 14).
- [x] `map.md`: Status closed, Decisions so far заполнен (14 строк), Not yet
  specified очищен, финальные цифры добавлены.

**Итог:** Destination достигнут; все тикеты 01–17 resolved, открытых
тикетов нет. Остаточные риски зафиксированы в `runbook-qwen4.md`
(RAM-гейт 20 GiB, холодные старты 8–29 c, словари effort).
