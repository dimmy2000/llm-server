# Task: финальная приёмка карты, откат и закрытие

Status: open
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
