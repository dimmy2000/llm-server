# Strata 0.2.28 Qwen4 — журнал попыток (2026-12-06)

| Попытка | Конфиг | Результат |
| :--- | :--- | :--- |
| 1 | Balanced, 256K, `--mtp …MTP.strata --spec 2`, reserve 1024 | `MTP init: cudaMalloc … out of memory` → exit 1 |
| 2 | Balanced, 256K, без MTP, reserve 2048 | старт ОК (50.3 % экспертов на карте, KV 0.12/2.58 GiB virtual) |
| 3 | Balanced, 262144, без MTP, бенч prefill | 40k: prefill 2444 tok/s, TTFT 16.4 s, decode 62.6 tok/s; 150k: 2336 tok/s, TTFT 64.5 s, decode 63 tok/s; на 250k-warmup движок умер: `q4lite elastic: KV grows…` + «out of RAM» (PLE 10.7 GiB не пиннится: RLIMIT_MEMLOCK=0, хост 8 МиБ; PLE читается с диска, но KV-рост вытесняет экспертов) |
| 4 | Balanced, 131072, без MTP | старт ОК (51.6 % экспертов, KV 0.12/1.29 GiB) |

Итог: `.strata`-пак на одной карте с 59 GiB RAM и хостовым memlock=8 МиБ
держит 40k/150k, но не 256K (KV-эластик вытесняет pinned-экспертов и
процесс умирает). Ограничения — `RLIMIT_MEMLOCK` (в контейнере compose стоит
`ulimit memlock=-1`, на хосте для бенча нужно поднимать через prlimit/systemd)
и RAM-тир.
