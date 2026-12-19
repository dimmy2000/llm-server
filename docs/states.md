[Назад](../README.md)

# Состояния движка роутера

Движок один (basalt v0.8.0); переходы запускает llama-swap (ADR-0009, ADR-0014).

```mermaid
stateDiagram-v2
    [*] --> Cold: docker compose up -d
    Cold: Контейнер поднимается, движок ещё не загружен
    Cold --> Starting: hooks.on_startup — прелоад qwen4-35b-a3b-basalt
    Starting: Basalt грузит веса (7–16 c), идёт health-check /health
    Starting --> Ready: веса загружены, движок резидентен
    Ready: Резидентен basalt v0.8.0 (Qwen4 NVFP4, peer на двух картах)
    Ready --> Stopped: PowerOff в UI, SIGTERM и graceful QUIT движка
    Stopped --> Starting: любой запрос снова поднимает движок
```

Ручных переходов нет: PowerOff в UI — единственный ручной стоп; следующий
запрос сам возвращает движок в строй. Конкурентные запросы во время старта
ждут (FIFO-сериализация v265); слотов два (`--max-running 2`).