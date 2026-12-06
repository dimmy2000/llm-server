# Task: финальный образ и прод-конфиг llama-swap с Qwen4

Status: open
Type: task
Blocked by: 11

## Question

(AFK) Внести выбранный портфель в прод-конфиг и собрать финальный образ.

Требования:

- `router/Dockerfile`: пины/стадии движков из тикета 04 (basalt, Strata
  0.2.x, llama.cpp), точные версии/хэши; новый тег образа; не сломать
  NInfer и `qwen3.8-27b`.
- `router/config.d/`: новые записи моделей с ID из решения 11, `cmd`,
  `proxy`/`checkEndpoint` где нужно, `capabilities` (text/image, tools,
  context), `stripParams`; RAM-гейты/launch-скрипты для strata/basalt.
- `router/config.yaml`: `hooks.on_startup` — по решению 11; проверить, что
  листинг `/v1/models` честный, без 404-ловушек.
- `router/docker-compose.yaml`: маунты артефактов Qwen4 (RO), env/ulimits,
  если нужны; тег образа.
- Удаление `strata-iq3`/`strata-iq2` — только если так решено в 11.
- Сборка без запуска на GPU (build); проверка `docker compose config`.

Resolved when: финальный образ собран, конфиги лежат в репозитории, Answer
содержит тег, дифф конфигов и пины; тикет 14 может поднимать стек.

## Answer
