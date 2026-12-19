# ADR-0011: NInfer capy-flash v0.16.11 и артефакт QUASAR-QAT для qwen3.8-27b

Status: accepted (2026-12-04); superseded by ADR-0014 (2026-12-19) — движок
NInfer и модель `qwen3.8-27b` выведены, решение историческое.

Связано: ADR-0003 (профиль NInfer), ADR-0006 (контракт бэкенда),
ADR-0009 (безпрофильная топология).

Обновляет пины движка NInfer и артефакт `qwen3.8-27b` из ADR-0003/0009;
топология, exclusive-группа и контракт трёх ID не меняются.

## Контекст

Механизм сбоев tool-calls установлен исследованием (ADR-0010,
`docs/research/0020-bifrost-toolcall-transparency.md`): деплой
NInfer v0.4.6 (`capy-flash`/`ninfer-tp2` @ `47d47864`) — all-or-nothing
парсер Qwen-разметки. Первый дефект области вызовов (undeclared-имя,
незакрытый parameter, quoted-разметка) отдаёт весь ответ текстом в
`content` — классы F1/F2. Форк уже содержит salvage-механику начиная с
v0.8.0; последний релиз на 2026-12-03 — v0.16.11. Апгрейд движка до
v0.16.11 — часть утверждённого плана исправления tool-calls.

Одновременно разработчик capy-flash рекомендует для двух 16-GiB GPU
артефакт `Feyd89/Qwen3.8-27B-QUASAR-QAT-nvfp4-NInfer`
(`qwen3_8_27b_quasar_nvfp4_dflash2.ninfer`): QUASAR-QAT NVFP4, 17.0 GiB
весов вместо 20.9 у официального NVFP4, качество в пределах шума,
DFlash2-драфтер, Vision и MTP. Прежний артефакт glfenix (21.54 GB) —
весовая часть официального NVFP4 плюс DFlash2; он больше и больше не
рекомендован.

## Решение

1. **Движок**: пин `ValerioDolci/capy-flash` (бывший `ninfer-tp2`)
   **v0.16.11**, ассет
   `capy-flash-v0.16.11-linux-x86_64-sm120a-ubuntu26.04.tar.gz`,
   SHA-256 `966cadf0786cfee4e6c37b3cee0af1f10044804fe14309618e99743483ca6596`.
   Бинарник по-прежнему `bin/ninfer-serve`; `/opt/ninfer/lib` остаётся
   первым в `LD_LIBRARY_PATH`. Добавлен
   `--chat-template /opt/ninfer/chat_templates/qwen3_8.jinja` из тарбола:
   он принимает роль `developer` и Responses `instructions`. Обновлено в
   тот же день: шаблон заменён переписанным v22.5
   (`qwen38-fixed-v22.5.jinja`, `router/ninfer/`, `docs/research/0018`) —
   дефолт голого ID стал thinking + `medium`, а не `xhigh` шаблона из
   тарбола.
2. **Модель**: `qwen3_8_27b_quasar_nvfp4_dflash2.ninfer` (19 178 873 092
   байт, SHA-256
   `98dbe62871101073cd4163e8286710dd0819216d971fa60d7c32e05ca51d58bf`)
   из `Feyd89/Qwen3.8-27B-QUASAR-QAT-nvfp4-NInfer`. Старый glfenix-артефакт
   остаётся на диске как точка отката.
3. **Настройки**: upstream-профиль `27b` (`serve-tp2.sh`) как база:
   `--tp 2 --devices 0,1 --kv-dtype int8 --max-context 196608
   --device-state-slots 4 --max-concurrency 1 --vision --vision-device 0
   --max-vision-tokens 4096 --host-state-slots 8 --host-kv-mib 8192
   --prefill-chunk 2048`; для артефакта с DFlash2 профиль сам подставляет
   `--spec dflash2 --draft-tokens 7 --lm-head-draft`. Наши добавки:
   `--host 127.0.0.1 --port ${PORT} --model-id qwen3.8-27b
   --chat-template … --default-max-tokens 16384 --pending-timeout-ms 600000`.
4. **Образ**: новый тег `llm-server/router:v265-capy0.16.11-strata1`;
   старый `v265-strata1-nollama` не удаляется — точка отката.
5. **Шов model-hooks**: логика F3 (`tool_choice`→`auto`) остаётся — v0.16.11
   по-прежнему отвергает forced/named `tool_choice` (`400`) и `required`.
   Лестница effort перекалибрована под новый движок и словарь
   `none|minimal|low|medium|high|xhigh|max|adaptive`.

## Последствия

- Классы F1/F2 смягчаются salvage-парсером: undeclared-вызов сохраняется
  как unknown-tool, незакрытые хвосты ремонтируются на stop, tail-prose
  отделяется от вызовов. F3 остаётся клиентской (шов).
- Модель компактнее (17.0 GiB весов) и с DFlash2 7; контекст 196608 вместо
  262144, KV `int8` вместо `nvfp4`, `--max-concurrency 1` вместо 2,
  host-тиры 8 слотов / 8 GiB включены профилем (в v0.4.6 на tp2 они были
  запрещены).
- Числовой `reasoning_effort` теперь `400 invalid_template_option` —
  клиенты должны присылать строку из словаря.
- Меньший контекст (196608) — осознанная плата за DFlash2 и Vision в
  16-GiB картах; при необходимости поднимается явным `--max-context` после
  замера VRAM.

## Верификация

Живая проверка 2026-12-04 — `docs/research/0017-capy-flash-quasar-qat.md`
(сырые выходы — в git-истории):

- старт 7.4 с, KV 196608 int8, host-тиры 8/8 GiB, DFlash2 split, Vision on
  device 0; свободная VRAM GPU1 898–943 MiB (красная линия 512 MiB держится);
- длинный префилл 48 143 токена — 7.45 с, минимум GPU1 941 MiB;
- автосвап: Strata iq3 30.5 с, обратно qwen 8.3 с;
- tool-calls: E3 и E6 — структурные вызовы, `required` через шов — 200,
  named `tool_choice` напрямую — 400, через шов — 200; effort-тиры
  перекалиброваны, `accept.sh` 7/7 PASS;
- **остаток**: E3d (цитата `<parameter=command>`/`<parameter=i>` при
  объявленных у `bash` именах) остаётся text-эмитом — upstream-парсер
  трактует объявленное имя как структуру внутри значения; это
  неоднозначность, а не регресс (на v0.4.6 — то же). Критерий приёмки в
  этой части не достигнут; закрытие требует правки upstream или клиентского
  salvage в шве.

## Откат

Вернуть `router/Dockerfile`, `router/docker-compose.yaml`,
`router/config.d/20-ninfer.yaml`, `router/fetch-model.sh` к коммиту до
ADR-0011, собрать/поднять старый образ `v265-strata1-nollama`; старый
артефакт glfenix остаётся на `/opt/models/`.
