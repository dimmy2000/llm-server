# Task: замеры llama.cpp (UD-Q4_K_XL / UD-Q6_K_XL, две карты)

Status: open
Type: task
Blocked by: 04, 05

## Question

(AFK) Прогнать Qwen4 в llama.cpp standalone на `UD-Q4_K_XL` и
`UD-Q6_K_XL` и собрать данные для решения по портфелю.

Обязательно:

- Остановить прод-стек на время прогона, вернуть после.
- Запуск по research 03: engram-таблица через `--ple`/shard-имена,
  `--mmproj mmproj-BF16.gguf`, `--load-mode mmap --lazy-mode on
  -ot per_layer_token_embd=CPU`, MTP `--spec-type draft-mtp
  --spec-draft-n-max 2`, `-sm layer`, `--moe-cache-mib`, KV F16/BF16,
  `--ctx-size 262144`.
- Оба кванта: одинаковый набор замеров; отдельно подобрать `--moe-cache-mib`
  и `-ngl`, чтобы влезть в 2×16 ГиБ + 59 ГиБ RAM; зафиксировать пиковую
  VRAM/RAM и своп.
- llm-bench: prefill 40k/150k/250k (3 прогона), decode-пробник, parallel
  solo/c2; сырцы — `assets/run-llamacpp-<quant>/`.
- 256K: проверить верхнюю границу, TTFT/decode, OOM; если KV не влезает —
  найти максимум и причину.
- Smoke: tools/`tool_choice`, structured output, vision, reasoning,
  streaming, `/v1/models`, `timings`, обрыв thinking.
- Подтвердить распределение по двум картам (слои/KV/эксперты) и min free
  GPU1.

Resolved when: Answer содержит таблицы по обоим квантам, флаги запуска,
красные линии, максимум контекста, вердикт и ссылки на сырцы.

## Answer
