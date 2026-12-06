# Task: замеры basalt (NVFP4, одна карта)

Status: open
Type: task
Blocked by: 04, 05

## Question

(AFK) Прогнать basalt с
`/opt/models/Qwen4-35B-A3B-Basalt/Qwen4-35B-A3B-NVFP4.basalt` standalone и
собрать данные для решения по портфелю.

Обязательно:

- Остановить прод-стек на время прогона, вернуть после; зафиксировать
  команды и состояние до/после.
- Запуск: `--gpu 0`, `kv int8`, `--max-context 262144` (и/или больше, если
  влезает), drafter по умолчанию, vision по необходимости; health.
- Холодный старт (до первого ответа), VRAM GPU0/GPU1 (min free GPU1),
  RAM/page-locked, своп, дисковое чтение engram.
- llm-bench: prefill 40k/150k/250k (3 прогона), decode-пробник, parallel
  solo/c2; сырцы — в `assets/run-basalt/`.
- Проверка 256K: запрос у верхней границы, TTFT/decode, отсутствие OOM;
  если 256K не влезает — найти максимум и причину.
- Smoke: tool call, forced tool_choice, vision, reasoning `xhigh|high|low|off`,
  streaming, `/v1/models`, обрыв thinking.
- Явно подтвердить/опровергнуть использование второй карты (ожидание:
  basalt однокарточный, GPU1 свободна).

Resolved when: Answer содержит таблицу замеров, красные линии, максимум
контекста, вердикт «годится/не годится» и ссылки на сырцы.

## Answer
