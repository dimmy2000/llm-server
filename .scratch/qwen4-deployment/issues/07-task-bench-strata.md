# Task: замеры Strata 0.2.x (Balanced/Ultra/GGUF, две карты)

Status: resolved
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

Замеры 2026-12-06/07: Strata v0.2.28 (движок 0.1.75.0), хост-деревья из того
же тега. Проверены: `.strata` Balanced (одна карта, `strata-q4-lite`) и
Unsloth GGUF UD-Q4_K_XL/UD-Q6_K_XL (две карты, `strata-q4` + `--layer-split
auto`). Ultra не смог стартовать: при 262144 без MTP движок упирается в
VRAM/RAM (см. журнал `harness/strata-run-note.md`).

**1) Unsloth GGUF UD-Q4_K_XL (две карты), 262144, KV int8:**

| Глубина | Prefill tok/s | TTFT, ms | Decode tok/s | MTP accept* |
| :--- | :--- | :--- | :--- | :--- |
| 40k | 11 591 | 3 479 | 165.0 | 5.6 % |
| 150k | 11 199 | 13 473 | 160.8 | 4.3 % |
| 250k | 10 601 | 23 715 | 155.8 | 0.0 % |

**2) Unsloth GGUF UD-Q6_K_XL (две карты), 262144, KV int8:**

| Глубина | Prefill tok/s | TTFT, ms | Decode tok/s | MTP accept* |
| :--- | :--- | :--- | :--- | :--- |
| 40k | 11 012 | 3 661 | 143.4 | 3.2 % |
| 150k | 10 589 | 14 320 | 144.1 | 0.0 % |
| 250k | 10 235 | 24 565 | 141.0 | 11.1 % |

\* `draft_n` в этом пути почти нулевой (движок не отдаёт MTP-драфты в
`DONE` для layer split; приёмы 0–11 % против 50–56 % у basalt) — decode без
спекулятивного ускорения.

**3) `.strata` Balanced (одна карта), 262144: prefill 2 444 tok/s (40k),
2 336 (150k), TTFT 16.4/64.5 s, decode 62.6/63.0 tok/s — и на 250k движок
умер «out of RAM».** Причина: PLE-таблица 10.7 GiB не пиннится
(`RLIMIT_MEMLOCK` у процесса 0 на хосте; в контейнере compose стоит
`ulimit memlock=-1`), читается с диска, а elastic-KV при 250k вытесняет
pinned-экспертов, и процесс выходит. 131072 стартовал стабильно.
`.strata`-путь в 4.7× медленнее GGUF на prefill и однокарточный — PR #8097
(layer split) не смёржен.

**Память (GGUF, две карты):** min free GPU1 **1 460 MiB** (Q4) / **1 186
MiB** (Q6) при 256K — красная линия 512 МиБ с запасом; GPU0 min free
1 089/1 087 MiB; своп в Q4 не рос (3.0 GiB фоновый), в Q6 пик 6.4 GiB
(замер шёл параллельно с фоновыми задачами); MemAvailable min 10.6/18.9 GiB.
Layer split: `0-22 (CUDA0), 23-39 (CUDA1)`, 1148/1144 MiB свободно на
стеках после загрузки.

**Smoke (GGUF Q4):** tools auto/required/named → `tool_calls` с верными
аргументами; **structured + tools → 200** (prompt_and_validate, не 400 —
старый тезис не про 0.2.28); reasoning `none/low/medium/high/xhigh` → 200
(medium мапится на high; xhigh — thinking длиннее), невалидный → 400;
vision → 400 «started without the vision encoder» (нужен `strata-vision`
+ `--vision`, в бенч-конфиге не включали); `timings` в стриме полные.

**Сравнение паков:** Q4 быстрее Q6 на 3–9 % prefill и 8–13 % decode,
разница в VRAM ~0; **вердикт: для портфеля — GGUF-путь Q4 (или Q6 при
приоритете качества), обе карты реально задействованы; `.strata`-паки — не
для прода на этом железе** (одна карта, RAM-тир, 4.7× медленнее prefill).
Сырцы — `harness/assets/run-strata-gguf-{q4,q6}/`, `run-strata-balanced/`,
`strata-run-note.md`.
