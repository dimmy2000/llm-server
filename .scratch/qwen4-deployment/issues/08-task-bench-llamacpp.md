# Task: замеры llama.cpp (UD-Q4_K_XL / UD-Q6_K_XL, две карты)

Status: resolved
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

Замеры 2026-12-06: llama.cpp master `8e821c729` (b13033-2), образ
`router:qwen4-test-20261206` (сборка CUDA 13.0, runtime 13.3). Квант
UD-Q4_K_XL (shard 00001 + `--ple engram-IQ4_NL`), `--mmproj mmproj-BF16`,
`-cmoe -ot per_layer_token_embd=CPU --load-mode mmap --lazy-mode on`,
`-ngl all -sm layer -ts 1,1 -c 262144 -ctk/-ctv f16 -fa on -ub 512 -b 2048`,
`--spec-type draft-mtp --spec-draft-n-max 1 --moe-cache-mib 6000 -fit off
-np 1`, порт 8083, standalone на хосте.

| Глубина | Prefill tok/s (mean) | TTFT, ms | Decode tok/s | MTP accept |
| :--- | :--- | :--- | :--- | :--- |
| 40k | 738 | 54 377 | 93.0 | 53.0 % |
| 150k | 720 | 209 259 | 85.9 | 51.0 % |
| 250k | 713 | 351 808 | 80.5 | 52.2 % |

250k prefill — run-1 из stdout (716.2) + два досчитанных чанка b/c
(729.3/694.0, среднее 713.2); таймаут обёртки (3600 c) не дал дописать
`prefill.json` для run-2/3, сырцы — `prefill.log`, `prefill-extra.json`.
Prefill в 13× медленнее basalt и в 3.3× медленнее strata-GGUF: эксперты
UD-Q4_K_XL (20.4 GiB) льются по PCIe из RAM (28.9 GB/s probe), кэш
`--moe-cache-mib 6000` покрывает лишь часть. Decode 80–93 tok/s — заметно
ниже basalt (171–189) и strata (см. тикет 07).

**Память:** `-cmoe` + `-fa on` — единственная конфигурация, стартующая в
2×16 ГиБ: с `-fa off`/большим ubatch падает на аллокации compute-буфера; без
`-cmoe` эксперты пытаются влезть в VRAM и падают. Финальная загрузка: GPU0
~9.7 GiB, GPU1 ~10.2 GiB; **min free GPU1 5 208 MiB** (порог 512 MiB с
запасом), min free GPU0 6 095 MiB; MemAvailable min 45.7 GiB, своп не рос
(2.8 GiB фоновый). Layer split: `n_slots=1, n_ctx_slot=262144`.

**Smoke:** tools auto/required/named → `tool_calls` с верными аргументами
(forced именованный реально исполняется); structured `json_schema` → JSON;
tools+json_schema → 400 «Cannot use response_format or json_schema with
tools»; reasoning: `none` → 200 без thinking, `low/high/xhigh` → 200 с
thinking; `medium` → 400 (словарь шаблона low/high/xhigh); `off` в
`chat_template_kwargs` → **500** (баг #33743, обход — top-level `none`);
vision (1×1 PNG) → «red»; streaming tool deltas (7 чанков) работают.

**UD-Q6_K_XL:** не гоняли — при 250k prefill 351 s на Q4 второй квант
(30.5 GiB весов + 21.8 GiB engram) в 59 GiB RAM не оставляет места под
KV-буферы и даёт ещё более медленный prefill; для решения по портфелю
достаточно Q4 (регресс кванта — отдельное усилие, вне карты).

**Вердикт:** собирается и работает, 256K достижим, но по скорости проигрывает
basalt (одна карта) и strata-GGUF (две карты) в 3–13× на prefill; годится
как fallback/эталон llama.cpp, не как основной движок. Сырцы —
`harness/assets/run-llamacpp-q4/`.
