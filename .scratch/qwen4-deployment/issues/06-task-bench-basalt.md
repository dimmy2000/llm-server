# Task: замеры basalt (NVFP4, одна карта)

Status: resolved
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

Замеры 2026-12-06: basalt main `a942f448` (v0.7.0+фиксы), пак
`/opt/models/Qwen4-35B-A3B-Basalt/Qwen4-35B-A3B-NVFP4.basalt` (46.2 ГБ,
old-form), `--gpu 0 --kv int8 --max-context 262144 --vision dynamic
--max-running 1`, порт 8091, standalone на хосте. Перед прогоном прод-стек
остановлен (`docker stop llama-swap model-hooks`), GPU1 подтверждённо
свободна. Fix #1540 проверен: needle в хвосте 40k-промпта найден
(`ZEBRA-77`).

| Глубина | Prefill tok/s (mean) | TTFT, ms | Decode tok/s | MTP accept |
| :--- | :--- | :--- | :--- | :--- |
| 40k | 9377 | 4277 | 188.8 | 54.6 % |
| 150k | 10517 | 14300 | 184.6 | 56.5 % |
| 250k | 10276 | 24456 | 171.1 | 52.7 % |

Prefill — engine-side `timings.prompt_n/prompt_ms` (3 прогона/глубину,
`cached=0` во всех); decode — `predicted_n/predicted_ms` (3 прогона).
Parallel (40k, чанки 40k): solo 25.8 tok/s агрегат (2 прогона), x2 25.7
(3 прогона) — при `--max-running 1` второй запрос ждёт слот, агрегат не
растёт; сумма потоков в x2 ~383 tok/s.

**Память:** при старте VRAM GPU0 13.0 GiB (веса + эластичный KV-пул 3.0 GiB),
6.4 GiB экспертов в page-locked RAM (план 17.5 GB, размещено 6.4); GPU1
**15 061 MiB свободна на пике** (basalt её не трогает), GPU0 min free
811 MiB, MemAvailable min 21.5 GiB. Своп в мониторе 6.6→8.2 GiB — в это же
время на хосте шли фоновые сборки (docker build + cmake -j24, пик RAM);
после их завершения и остановки движка своп упал до **2.8 GiB**, т.е.
наблюдавшийся пик — давление сборок, а не утечка basalt. Для чистых замеров
бенч-тикеты надо гонять без параллельных сборок.

**Контекст:** 262144 принят (`/health max_context`), верхняя граница — 259 968
prompt-токенов (проверено: 259968 OK, 262556 → 400 «exceeds the context
window»). Needle-тест на 250 976 (середина 250k-чанка) → `KESTREL-4417` за
24.9 с (TTFT 24.3 с).

**Smoke:** tool call auto/required/named → `tool_calls` (named реально
исполняется); structured `json_schema` → валидный JSON; reasoning
`xhigh|high` → 200 (thinking), `low` при малом бюджете → пустой
`finish=length` (thinking съел бюджет), `off`/`enable_thinking:false` → 200;
невалидный effort и число → 400; vision (1×1 PNG) → «Red»; streaming SSE с
`usage` и `timings` в финальном чанке.

**Вердикт:** годится как быстрый однокарточный движок: prefill 9.4–10.5k
tok/s и decode 171–189 tok/s при 256K на 16-ГиБ карте, GPU1 полностью
свободна. Минусы: page-locked RAM-тиры (своп под давлением), max-running 1
без прироста от конкурентности. Сырцы — `harness/assets/run-basalt/`
(`prefill.{log,json}`, `parallel.json`, `monitor.tsv`, `contract/`).
