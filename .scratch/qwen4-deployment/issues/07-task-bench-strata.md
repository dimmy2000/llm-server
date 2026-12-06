# Task: замеры Strata 0.2.x (Balanced/Ultra/GGUF, две карты)

Status: open
Type: task
Blocked by: 04, 05

## Question

(AFK) Прогнать Qwen4 в Strata 0.2.x standalone на скачанных артефактах и
собрать данные для решения по портфелю.

Обязательно:

- Остановить прод-стек на время прогона, вернуть после.
- Артефакты: `.strata` Balanced и Ultra; отдельно strata на
  `UD-Q4_K_XL` (1M-путь). PLE-таблица Q4/Q8, MTP/Vision — по конфигу
  research 02.
- Конфиг двух карт: `gpu: "0,1"`/split/peer по research; если двухкарточный
  режим падает (#7880/#7959) — зафиксировать ошибку и снять single-card
  fallback; красная линия GPU1.
- Холодный старт, VRAM обоих GPU, page-locked RAM, RAM-гейт, своп;
  engram/PLE на SSD.
- llm-bench: prefill 40k/150k/250k (3 прогона), decode-пробник, parallel
  solo/c2 для каждого пака; сырцы — `assets/run-strata-<pack>/`.
- 256K: проверить верхнюю границу, TTFT/decode, OOM; для GGUF-пути — 1M
  best effort, но 256K обязателен.
- Smoke: tools/forced tool_choice, structured output (+tools — ожидаемый
  400?), vision, reasoning `none|low|medium|high`, streaming, `/v1/models`,
  обрыв thinking, поле `model` в ответе.
- Сравнить паки между собой по скорости/памяти/контексту.

Resolved when: Answer содержит таблицы по каждому паку, статус двух карт,
красные линии, максимум контекста, вердикт и ссылки на сырцы.

## Answer
