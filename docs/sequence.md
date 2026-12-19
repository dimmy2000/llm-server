[Назад](../README.md)

# Последовательность первого запроса

Контейнер поднят, `hooks.on_startup` прелоадит basalt. Клиент отправляет
первый запрос к `qwen4-35b-a3b-basalt`.

```mermaid
sequenceDiagram
    autonumber
    participant C as Клиент
    participant R as Роутер (llama-swap :8080)
    participant B as basalt (Qwen4 NVFP4, peer GPU0+GPU1)

    Note over R: hooks.on_startup — прелоад qwen4-35b-a3b-basalt
    R->>B: cmd /opt/basalt/bin/basalt serve …
    B-->>R: GET /health — 200 (движок готов, резидентен)
    C->>R: POST /v1/chat/completions, model qwen4-35b-a3b-basalt
    Note over R: stripParams: repetition_penalty
    R->>B: запрос клиента (--host 127.0.0.1)
    B-->>R: поток ответа (timings в стриме; поле model — alias конфига)
    R-->>C: поток ответа
```

Окно молчания холодной загрузки (7–16 c) при `sendLoadingState: false` не
показывается клиенту — индикатор только в логах контейнера (ADR-0006).
После первого запроса движок остаётся резидентным (`globalTTL: 0`).