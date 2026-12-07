# Runbook: Qwen4-35B-A3B (basalt / Strata 0.2.28)

[Назад](../README.md) · ADR-0012 · карта `.scratch/qwen4-deployment/`

Три модели на `:8080` (шов `model-hooks` → llama-swap `:8081`):

| ID | Движок | Контекст | Карты | Холодный старт |
| :--- | :--- | :--- | :--- | :--- |
| `qwen3.8-27b` | NInfer TP=2 v0.16.11 | 196608 | 2 (P2P) | ~7–9 c |
| `qwen4-35b-a3b-basalt` | basalt main `a942f448` | 262144 | 1 (GPU0) | ~8–25 c |
| `qwen4-35b-a3b-strata` | Strata 0.2.28 GGUF Q6 | 262144 | 2 (layer split) | ~18–29 c |

## Обычные операции

```bash
docker compose up -d --wait --wait-timeout 1800
docker compose logs -f llama-swap
docker compose restart llama-swap      # после правок config.d/*, router/strata/*
docker compose build llama-swap        # после смены пинов в router/Dockerfile
docker compose down --remove-orphans
```

Проверка: `curl -s :8080/v1/models | jq -r '.data[].id'` — три ID.
Правка `router/config.yaml` (одиночный маунт) требует
`up -d --force-recreate llama-swap`; `config.d/` и `router/strata/` — обычный
`restart`.

## Артефакты Qwen4

- basalt: `/opt/models/Qwen4-35B-A3B-Basalt/Qwen4-35B-A3B-NVFP4.basalt`
  (46.2 ГБ, old-form; нужен пин main ≥ `97c1041` — иначе теряется хвост
  промптов, issue #1540).
- Strata Q6: `/opt/models/Qwen4-35B-A3B-GGUF/prepared/trunk40-q6.gguf`
  (28.3 ГБ) + `pack-q6/` (782 МБ) + `engram/Qwen4-35B-A3B-engram-Q8_0.gguf_file`
  (21.8 ГБ). Подготовка (идемпотентно):
  `.scratch/qwen4-deployment/harness/init-qwen4-models.sh`.
- RAM-гейт strata: `MemAvailable ≥ 20 ГиБ`, иначе мгновенный `500`-отказ
  upstream-команды с причиной в логах (fail fast, ретраев нет).

## Типовые отказы

| Симптом | Причина / действие |
| :--- | :--- |
| `500 upstream command exited prematurely` на strata-ID | RAM-гейт: `strata: RAM gate: need 20GiB, MemAvailable …` в `docker logs llama-swap`. Освободить память/повторить; NInfer выгружается сам до старта Strata. |
| `MTP init: cudaMalloc … out of memory` | Запуск `.strata`-пака с `--mtp` при 256K (не наш прод-путь). Убрать MTP или уменьшить ctx. |
| basalt: `request exceeds the context window` | prompt+max_tokens > 262144 (верх — 259 968); уменьшить промпт/max_tokens. |
| basalt/strata: `libcudart.so.13` not found | `LD_LIBRARY_PATH=/usr/local/cuda-13.3/lib64` в пер-модельном `env:` (уже задан). |
| Qwen4 через `:8080` даёт 403 | Host/Origin-нормализация шва; проверить, что запрос идёт через `:8080`, а не напрямую в `:8081`. |
| Strata vision 400 «started without the vision encoder» | `--vision` + `strata-vision` не включены в прод-конфиге (текст работает). |
| `qwen3.8-27b` просит `403`/не отвечает | Шов и NInfer-слой не менялись; см. `docs/runbook-strata.md`/README model-hooks. |

Логи: `docker logs llama-swap` (stdout движков), файл-лог Strata —
`docker exec llama-swap cat /opt/strata/strata-qwen4-strata.log`.
basalt: `docker exec llama-swap sh -lc 'ls ~/.cache/basalt/*/engine.log'`
(в контейнере HOME=/root).

## Красные линии

- GPU1 (дисплейная) ≥ 512 MiB свободной VRAM под нагрузкой. Замеры:
  basalt — GPU1 не тронута (~15 ГиБ свободно); strata Q6 — min free
  ~1.2–1.5 ГиБ при 256K.
- Без постоянного свопа; 59 ГиБ RAM.
- `qwen3.8-27b` обязан продолжать работать после любых изменений.

## Откат

1. `docker compose down`; вернуть в `router/docker-compose.yaml`
   `image: llm-server/router:v265-capy0.16.11-strata1` (образ на месте) или
   `git checkout 22b47f47ef^ -- router/` (прежние Dockerfile/config.d/compose).
2. `docker compose up -d --wait --wait-timeout 1800`.
3. Проверить `/v1/models` — три прежних ID (`qwen3.8-27b`, `strata-iq3`,
   `strata-iq2`), smoke `qwen3.8-27b`.
4. Вернуть opencode: `cp ~/.config/opencode/opencode.jsonc.bak-20261207-qwen4
   ~/.config/opencode/opencode.jsonc`.

Подробности замеров и решений — `.scratch/qwen4-deployment/` (research 01–03,
тикеты 06–08, 10, 11, 14) и ADR-0012.