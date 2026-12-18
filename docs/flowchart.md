[Назад](../README.md)

# Схема работы роутера

```mermaid
graph TD
    A["Клиент: OpenAI-совместимый запрос на :8080"] --> P["model-hooks: tool_choice и reasoning_effort по телу для qwen3.8-27b (ADR-0010)"]
    P --> B["llama-swap v265 (:8081): разбор model-ID"]
    B --> C{"Какой ID запрошен?"}

    C -- "qwen3.8-27b" --> E["NInfer: ninfer-serve TP=2 (две карты)"]
    C -- "qwen4-35b-a3b-basalt" --> F["basalt serve: Qwen4 NVFP4 v0.8.0 (peer: main GPU0 + GPU1)"]
    C -- "qwen4-35b-a3b-strata" --> G["strata-launch.sh (cmd без shell)"]
    G --> H{"RAM-гейт: MemAvailable >= 20 GiB?"}
    H -- "нет" --> I["Быстрый отказ 500, причина в логах контейнера"]
    I --> J["Освободить RAM на хосте и повторить запрос"]
    J --> G
    H -- "да" --> K["exec serve/server.py: движок = тот же PID, что трекает llama-swap"]

    B --> L{"Целевой движок уже резидентен?"}
    L -- "нет" --> M["Exclusive-группа v265: unload вытесняемого движка (SIGTERM)"]
    M --> C
    L -- "да" --> C

    E --> N["Health-check целевого движка, прокси запроса"]
    F --> N
    K --> N
    N --> O["Ответ клиенту, cold-start платит первый запрос"]
```

Порядок unload -> start даёт дефолтная exclusive-группа llama-swap: старт
целевого движка начинается только после выхода вытесненных бэкендов, поэтому
RAM-гейт Strata видит реальные остатки памяти. Ручного шага переключения нет:
выбор model-ID в клиенте и есть переключение движка (ADR-0008, ADR-0012).

Шов `model-hooks` (ADR-0010) — единственная точка входа `:8080`: он правит тело
запроса к `qwen3.8-27b` (`tool_choice`, `reasoning_effort`) и пересылает всё
остальное без изменений (Qwen4-тело не трогается).
