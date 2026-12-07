[Назад](../README.md)

# Последовательность запроса и автоматического свапа

Запрос к `qwen4-35b-a3b-strata`, когда резидентен NInfer (дефолтный старт
контейнера).

```mermaid
sequenceDiagram
    autonumber
    participant C as Клиент
    participant H as Шов (model-hooks :8080)
    participant R as Роутер (llama-swap :8081)
    participant N as NInfer (резидент)
    participant S as Strata 0.2.28 (Qwen4 GGUF, две карты)

    C->>H: POST /v1/chat/completions, model qwen4-35b-a3b-strata
    Note over H: Qwen4 вне защищаемых models - тело не меняется
    H->>R: запрос на 127.0.0.1:8081
    Note over R: Целевой движок не резидентен, работает exclusive-группа
    R->>N: SIGTERM, выгрузка резидентного бэкенда
    N-->>R: процесс вышел, page-locked RAM освобождена
    R->>R: cmd strata-launch.sh 20971520 config port
    Note over R: Порог MemAvailable 20 GiB, при нехватке - мгновенный 500
    R->>S: exec serve/server.py, движок слушает выделенный порт
    S-->>R: GET /health - 200, движок готов
    Note over R,S: Тело запроса: стрипается repetition_penalty
    R->>S: запрос клиента
    S-->>R: поток ответа, поле model - alias конфига
    R-->>H: поток ответа
    H-->>C: поток ответа
```

Другие переходы (`basalt` на `strata`, Qwen4 на `qwen3.8-27b`) идут тем же
путём: выгрузка текущего движка, старт целевого, прокси запроса. Окна молчания
холодной загрузки (8–29 c у Qwen4, ~7 c у NInfer) при
`sendLoadingState: false` не показываются клиенту — индикатор только в логах
контейнера (ADR-0006).
