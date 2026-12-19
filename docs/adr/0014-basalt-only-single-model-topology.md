# ADR-0014: basalt — единственная модель, шов model-hooks удалён

Status: accepted (2026-12-19, владелец; реализация и живая приёмка —
2026-12-19).

Supersedes ADR-0008 (Strata в роутер-контейнере), ADR-0009 (три model-ID),
ADR-0010 (шов `model-hooks`), ADR-0011 (NInfer capy-flash v0.16.11) и
ADR-0012 (Qwen4: basalt + Strata) в части состава моделей и публичного входа.
ADR-0013 (basalt v0.8.0: peer, nvfp4, ctx 1M, парковка) остаётся в силе.

## Контекст

Qwen4-35B-A3B на basalt v0.8.0 прошёл приёмку 2026-12-18 (ADR-0013): peer на
двух картах, контекст 1M, два слота, нативные tool-calls и structured output,
vision, минимум 721–734 MiB свободной VRAM на дисплейной GPU1, decode
67.2 tok/s на 1M-промпте. Две другие модели перестали нести нагрузку:
`qwen3.8-27b` (NInfer TP=2) и `qwen4-35b-a3b-strata` (Strata 0.2.28 GGUF) не
покрывают ни одной клиентской потребности, которую не закрывает basalt.

Цена трёх моделей — три цепочки сборки в образе, три набора артефактов,
движок-специфичные оговорки (RAM-гейт Strata, loopback-guard NInfer) и
поддерживаемый шов `model-hooks` (ADR-0010), который существовал только ради
`qwen3.8-27b`: F3 (принуждающий `tool_choice` → `400`) и F4 (`reasoning_effort`
съедает малый бюджет), плюс нормализация `Host`/`Origin` под guard NInfer
0.16.11+. Qwen4-тело шов не правил (карта `qwen4-deployment`, тикет 13).

## Решение

1. **Публичный контракт — один ID** `qwen4-35b-a3b-basalt` (display-имя
   `Qwen4 35B A3B NVFP4 (basalt)`). ID сохранён, чтобы не менять внешние
   конфиги (omp, opencode, bifrost); суффикс `-basalt` остаётся историческим
   именем движка. Hindsight уже использует basalt-ID.
2. **Конфигурация**: `router/config.d/` содержит только
   `40-qwen4-basalt.yaml`; `hooks.on_startup` прелоадит basalt; `sendLoadingState:
   false`, `ulimits.memlock: -1` и `stripParams: repetition_penalty` остаются.
3. **Образ**: llama-swap v265 + basalt v0.8.0, тег
   `llm-server/router:v265-basalt0.8.0`. Стадии, build-args и build-контексты
   NInfer/Strata удалены; `router/ninfer/`, `router/strata/`,
   `router/qwen4-tokenizer/`, `router/fetch-model.sh` и
   `scripts/qwen4/init-qwen4-models.sh` удалены.
4. **Шов `model-hooks` удалён целиком** (сервис, код, тесты, `accept.sh`,
   `hooks.json`, `compose.patch`, `modelhooks-check.*`, `repro/`). llama-swap
   снова занимает публичный `8080:8080`; systemd-таймер
   `modelhooks-check.timer` на хосте снят.
5. **Судьба изменений, пришедших с model-hooks**: апгрейд NInfer до capy-flash
   v0.16.11, артефакт QUASAR-QAT, chat template v22.5 и нормализация
   `Host`/`Origin` сняты вместе с движком; `sendLoadingState: false` (независимое
   решение 2026-10-18), `memlock` и `stripParams` оставлены.
6. **Документация**: корневые доки и схемы переписаны под одну модель; ADR
   ниже помечены superseded; `docs/research/` и исторические ADR сохранены как
   датированная запись; `docs/plans/` и `docs/runbook-strata.md` удалены.

## Отвергнутые альтернативы

- **Оставить NInfer второй моделью** — ещё 19 ГБ артефакта, loopback-guard и
  шов ради F3/F4, при отсутствии клиентской потребности; basalt покрывает
  vision, tools и 1M.
- **Оставить Strata запасным GGUF-путём** — RAM-гейт, 256K, холодный старт
  18–29 c и меньший prefill без выигрыша для клиентов.
- **Оставить `model-hooks` как универсальный трансформ на будущее** — активного
  субъекта нет, Qwen4-тело править не нужно; пассивный passthrough — лишняя
  точка отказа и сопровождения.
- **Переименовать ID в `qwen4-35b-a3b`** — синхронизация четырёх внешних
  конфигов ради косметики; возможна отдельным шагом.

## Последствия

- Один движок, один артефакт, один путь холодного старта (7–16 c; basalt
  прелоадится на старте), свапа больше нет.
- Публичный `:8080` без аутентификации, как и раньше. Нормализации `Host` в шве
  больше нет: basalt пропускает keyless `/v1` с LAN IP-`Host` (проверено
  smoke-запросом по bifrost-пути в приёмке); имя машины разрешено явно
  (`--allowed-host dimmy-server`), прочие имена получают `403`.
- Удалённые ID до отдельного шага чистки внешних конфигов отвечают ошибкой
  llama-swap; omp/opencode/bifrost и Hindsight продолжают работать с basalt-ID.
- Откат: `git checkout` + локальный образ `v265-capy0.16.11-qwen4` (остаётся в
  кэше Docker) и веса на диске; образ `model-hooks:v1` также остаётся локально.
- Доказательства диагноза F3/F4 (`router/model-hooks/repro/`) остаются в
  git-истории (коммит `04bb30b`) и в `docs/research/0020`.