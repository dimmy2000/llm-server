# 03 — Прод-переключение Qwen4-basalt на v0.8.0: peer, nvfp4, два слота

**What to build:** модель `qwen4-35b-a3b-basalt` в llama-swap запускается на basalt v0.8.0 с новым NVFP4-паком из тикета 01 в режиме `--gpu 0,1 --gpu-mode peer` (main — недисплейная GPU0, peer — дисплейная GPU1 с `--peer-reserve-mib 1024`), с `--kv nvfp4`, `--max-running 2`, выбранным в тикете 02 `--max-context`, `--vision dynamic`, `--ple-io direct` и `--ram-reserve-mib 10240`. Публичный API через `:8080` продолжает отдавать три прежних ID, а capability-контекст basalt соответствует фактическому `max-context`. При невозможности использовать `nvfp4` конфиг переключается на `int8` с той же проверкой и фиксацией причины.

**Blocked by:** 02 — Образ с basalt v0.8.0 и `gpu-plan` под peer + nvfp4.

**Status:** resolved

- [x] `qwen4-35b-a3b-basalt` стартует на новом паке с basalt v0.8.0 и согласованными флагами; стартовый лог/метрики подтверждают выдачу двух слотов.
- [x] `/v1/models` на `http://localhost:8080` показывает те же три ID; у basalt обновлены capability-контекст и входные модальности (text, image).
- [x] Через публичный `:8080` проходят: текстовый чат, tool calls (auto, required, именованный), structured output и image-запрос; холодный старт завершается успешно.
- [x] Переключение на `qwen3.8-27b` и обратно работает; NInfer TP=2 не затронут.
- [x] Если `nvfp4` не стартует или не проходит smoke-проверку, модель переведена на `int8`, причина зафиксирована, проверка повторена и пройдена.
- [x] Фактические версии, путь к паку и значения запуска зафиксированы в комментарии к тикету как база для приёмки.

## Comments

**2026-12-18 — выполнен.**

### Образ и движок

- Прод-образ `llm-server/router:v265-capy0.16.11-qwen4` пересобран из
  `router/Dockerfile` (пин `v0.8.0` из тикета 02) и перезаписан;
  digest `sha256:b7080aae61fcff50fe88c8c97fd9fe47d8101f7fd19f37bd620a14af0ad48242`.
  Контейнер `llama-swap` пересоздан через
  `docker compose up -d --wait --wait-timeout 1800` и работает на этом образе.
- Внутри образа: `/opt/basalt/bin/basalt --version` → `v0.8.0`; присутствует
  `/opt/basalt/bin/basalt-vision` (2 516 672 байта). Коммит движка —
  `bb70ebecd4fa0a0413aceaa42922f36b3fe810b7` (подтверждение из тикета 02).
- Пак: `/opt/models/Qwen4-35B-A3B-Basalt-20261215/Qwen4-35B-A3B-NVFP4.basalt`
  (в контейнере `/models/Qwen4-35B-A3B-Basalt-20261215/Qwen4-35B-A3B-NVFP4.basalt`),
  размер `34 384 266 513` байт, SHA-256
  `09bc931b1a7b8e2544fcc2b9d8c567f72e778fd4b4cbad0d7c21f7a74e3d07c0`
  (перепроверено на хосте, совпадает). Старый пак
  `/opt/models/Qwen4-35B-A3B-Basalt/Qwen4-35B-A3B-NVFP4.basalt` остался
  нетронутым.

### Прод-конфиг

Изменён `router/config.d/40-qwen4-basalt.yaml`:

```text
/opt/basalt/bin/basalt serve /models/Qwen4-35B-A3B-Basalt-20261215/Qwen4-35B-A3B-NVFP4.basalt
  --gpu 0,1 --gpu-mode peer --peer-reserve-mib 1024
  --kv nvfp4 --max-context 1048576 --vision dynamic --max-running 2
  --ple-io direct --ram-reserve-mib 10240
  --alias qwen4-35b-a3b-basalt --host 127.0.0.1 --port ${PORT}
```

`capabilities.context` обновлён с `262144` до `1048576`; модальности —
`in: [text, image]`, `out: [text]`, `tools: true`. `max-context 1048576`
взят из `--gpu-plan` тикета 02 (`verdict = fits`, все 10 240 экспертов в
VRAM, два слота).

### Старт basalt и подтверждение двух слотов

Стартовые строки из `docker logs llama-swap`:

```text
[server] qwen4-35b-a3b-basalt  peer-reserve=1024MiB kv=nvfp4 ctx=1048576 ple-io=direct ram-reserve=10240MiB max-running=2 spec=8 temp=1.0 top_p=0.95 top_k=20 vision=gpu0
[server] loaded   32.5GiB 9.9s  cuda0=13.5GiB cuda1=12.9GiB ram=6.1GiB
[server] kv       0.1/10.6GiB cuda0 elastic slots=2 ceiling=1559552
[server] slots    slots 2 × up to 1048576 ctx, others queue
[server] weights  loaded, ctx=1048576 images=on
```

Запусков с `--kv nvfp4` было несколько (в том числе чистые холодные после
вытеснения Strata/NInfer): загрузка весов занимала ~6.8–9.9 c, каждый раз
лог подтверждал `slots 2 × up to 1048576 ctx`. `nvfp4` стартует и проходит
smoke-проверку, поэтому запасной `int8` не потребовался; план `int8` из
тикета 02 остаётся запасным вариантом.

### `/v1/models` через `:8080`

Три прежних ID на месте; у basalt:

```json
{
  "id": "qwen4-35b-a3b-basalt",
  "context_length": 1048576,
  "context_window": 1048576,
  "architecture": {
    "input_modalities": ["text", "image"],
    "modality": "text+image->text",
    "output_modalities": ["text"]
  },
  "capabilities": {"function_calling": true, "vision": true}
}
```

### Smoke через публичный `:8080`

Все запросы к `POST http://localhost:8080/v1/chat/completions` с
`model=qwen4-35b-a3b-basalt`, `reasoning_effort=none`:

| Проверка | Ответ |
| :--- | :--- |
| Текстовый чат («столица Франции?») | `200`, `content="Париж"` |
| `tool_choice: "auto"` + `calculator` | `200`, `finish_reason=tool_calls`, `calculator{"a":2,"b":2}` |
| `tool_choice: "required"` + `calculator` | `200`, `finish_reason=tool_calls`, `calculator{"a":2,"b":2}` |
| Именованный `tool_choice` `calculator` | `200`, `finish_reason=tool_calls`, `calculator{"a":2,"b":2}` |
| Structured output `response_format: json_schema` | `200`, `content="{\"country\": \"France\", \"capital\": \"Paris\"}"`, JSON валиден по схеме |
| Image-запрос (сплошной красный PNG 64×64 data URL) | `200`, `content="красный"` |

Холодный старт basalt через `:8080` завершается успешно (в замерах с
очередью внешнего трафика на Strata запрос ждал очереди, сам cold start
basalt — ~7–10 c по логам загрузки весов). Во время прогонов внешние клиенты
продолжали работать со Strata; все smoke-запросы в итоге прошли `200`.

### Переключение и NInfer TP=2

- `qwen3.8-27b` через `:8080`: `200`, `content="Берлин"` (и повторно
  `content="Мадрид"`), затем сразу запрос к `qwen4-35b-a3b-basalt` прошёл
  `200`, `content="Лиссабон"` (переключение NInfer → basalt подтверждено).
- Также подтверждены переходы Strata → basalt и basalt → NInfer.
- NInfer не изменён: в логе старта по-прежнему
  `capacity | KV 196,608 tokens, int8, explicit` и
  `tensor parallel | tp 2 on devices 0,1 | p2p on`, ответы `qwen3.8-27b`
  корректны.

### Изменённые файлы

- `router/config.d/40-qwen4-basalt.yaml` — путь к новому паку, флаги
  peer/nvfp4/2 слота/1M, capability-контекст 1048576.
- `router/Dockerfile` — пин basalt `v0.8.0` и адаптация Python-окружения
  (из тикета 02); этим тикетом образ собран в прод-тег.
