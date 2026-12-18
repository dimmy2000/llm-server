[Назад](../README.md)

# Состояния бэкендов роутера

Ровно один бэкенд резидентен в любой момент времени; переходы запускает сам
llama-swap по запросу к любому из трёх публичных ID (ADR-0008, ADR-0012).

```mermaid
stateDiagram-v2
    [*] --> Cold: docker compose up -d
    Cold: Контейнер поднимается, движки ещё не загружены
    Cold --> ParentReady: hooks.on_startup - прелоад qwen3.8-27b (NInfer)

    ParentReady: Резидентен NInfer (qwen3.8-27b, две карты)
    BasaltReady: Резидентен basalt v0.8.0 (Qwen4 NVFP4, peer на двух картах)
    StrataReady: Резидентна Strata 0.2.28 (Qwen4 GGUF, две карты)
    Swapping: Exclusive-группа выгружает резидентный движок (SIGTERM)
    Starting: Целевой движок грузит веса, идёт health-check
    Refused: Быстрый 500 с причиной в логах контейнера, ретраев нет
    Stopped: Движок выключен кнопкой PowerOff в UI llama-swap

    ParentReady --> Swapping: запрос к qwen4-35b-a3b-basalt или -strata
    BasaltReady --> Swapping: запрос к другому ID
    StrataReady --> Swapping: запрос к другому ID
    Stopped --> Swapping: любой запрос к Qwen4-ID
    Swapping --> Starting: вытесненный движок вышел, память освобождена
    Starting --> ParentReady: целевой - NInfer
    Starting --> BasaltReady: целевой - basalt, обе карты свободны (peer)
    Starting --> StrataReady: целевой - Strata, порог MemAvailable пройден
    Starting --> Refused: RAM-гейт не пройден или движок упал на старте
    Refused --> Swapping: повторный запрос после освобождения RAM
    BasaltReady --> Stopped: PowerOff в UI, SIGTERM движка
    StrataReady --> Stopped: PowerOff в UI, SIGTERM и graceful QUIT движка
```

Ручных переходов нет: выбор ID в клиенте или UI llama-swap и есть управление;
PowerOff в UI — единственный ручной стоп.
