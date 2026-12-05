[Назад](../../README.md)

# 0017. capy-flash v0.16.11 + QUASAR-QAT: проверка на железе

Даты: 2026-12-04. Железо: 2× RTX 5070 Ti 16 GiB (GPU1 — дисплейная), 59 GiB
RAM, драйвер `615.71.09-p2p`. Решения — ADR-0011, план — карта
`.scratch/qwen38-toolcalls` (тикет 06). Сырые выходы —
`.scratch/qwen38-toolcalls/exec/06-apply/assets/`.

## Что проверялось

Апгрейд NInfer v0.4.6 → capy-flash v0.16.11 и переход с glfenix-артефакта
(21.54 GB) на рекомендованный `Feyd89/Qwen3.8-27B-QUASAR-QAT-nvfp4-NInfer`
(`qwen3_8_27b_quasar_nvfp4_dflash2.ninfer`, 19.18 GB). Конфигурация — upstream
профиль `27b` без `--embedding-host`, плюс `--chat-template`, `--model-id`,
`--default-max-tokens 16384`, `--pending-timeout-ms 600000`
(`router/config.d/20-ninfer.yaml`).

## Старт движка

Строки старта (`docker logs llama-swap`):

```
weights ready | 18.9 GiB | 4.3s | 4.42 GiB/s
pinning host state | 1.46 GiB         host state pinned | 195 ms
pinning host KV | 8.00 GiB            host KV pinned | 967 ms
engine ready | Qwen3_5ForCausalLM | total 7.4s | weights 18.9 GiB
capacity | KV 196,608 tokens, int8, explicit | pages 3,072/3,072 | runtime 3.95 GiB | free 897.8 MiB
tensor parallel | DFlash2 proposal head: split by vocabulary
tensor parallel | DFlash2 drafter: split (16/4 attention heads, MLP halves per rank; selector on rank 1)
context cache | 1 active + 4 cached device states | host 8 states, 8.00 GiB KV
media | Vision on device 0 | 16 preprocess workers | cache 1.00 GiB | live 2.00 GiB
listening on http://127.0.0.1:5800 | model qwen3.8-27b | auth disabled
```

- Холодный старт — **7.4 с** (прежний профиль ~6–8 с), веса 18.9 GiB при
  чтении 4.4 GiB/s (17.0 GiB в карточке артефакта — транк, в стартовом
  чтении движка — уже с DFlash2; файл на диске 19.18 GB).
- KV-пул — 196 608 токенов, `int8`, фиксированный (`explicit`), runtime
  3.95 GiB.
- `--profile 27b` сам подставил DFlash2 7 + `--lm-head-draft`: в `cmd` нет
  `--spec`, движок увидел `dflash2`-компонент артефакта.
- Host-тиры профиля активны: 8 host-state слотов + 8 GiB host-KV
  (page-locked ~9.5 GiB с host state).
- Свободная VRAM дисплейной GPU1 на старте — **897.8 MiB**, после
  swap-цикла — **943 MiB** (`nvidia-smi`), выше красной линии 512 MiB.
- `[ERROR] failed to preload model qwen3.8-27b: status 404` — прежняя
  косметика: у NInfer нет warmup-эндпоинта, прелоад при этом прогревает
  движок.

## Длинный префилл

Запрос с промптом 48 143 токена и `max_completion_tokens: 64`,
`reasoning_effort: none` — 7.45 с суммарно (префилл + 24 токена ответа),
`finish=stop`, ответ по существу. Минимум свободной VRAM GPU1 за прогон —
**941 MiB**. KV-пул не растёт от длины запроса (предвыделен).

## Swap

- Запрос к `strata-iq3` при резидентном NInfer — **30.5 с** (unload NInfer →
  RAM-гейт → старт Strata), ответ 200 (`finish=length` при `max_tokens: 16` —
  thinking съел бюджет; поле `model` — native-ID, как задокументировано).
- Обратный запрос к `qwen3.8-27b` — **8.3 с** холодного старта, `finish=stop`,
  ответ «OK.» с `enable_thinking: false`. Автосвап и exclusive-группа после
  пересборки образа работают.

## Tool-calls и reasoning

Через публичный шов `:8080` (model-hooks), движок за ним:

| Проверка | Результат |
|---|---|
| простой чат, `enable_thinking: false` | 200, `finish=stop`, «Четыре» |
| `tool_choice: required` (через шов → `auto`) | 200, `finish=tool_calls`, `calculator{2,2}` |
| E3 (незакрытый `<parameter=x` в аргументе) | 200, `finish=tool_calls`, `bash` с валидными аргументами — **salvage сработал** |
| E6 (реальный 29.8 КБ промпт, 15 инструментов, SSE) | 200, `finish=tool_calls`, структурный `bash`-вызов; 208 символов прозы отделены от вызова |
| E4 (named `tool_choice`) напрямую в движок | 400 `tool_choice_not_supported` (ожидаемо) |
| E4 через шов | 200, `finish=stop` (F3 закрыт швом) |
| E5 `xhigh` @128 напрямую | `finish=length`, reasoning 128, content 0 (механика F4) |
| E5 через шов | reasoning 0, content 475 — тир `none` |
| **E3d (цитата разметки с declared-именами)** | **200, text-эмит: вызов не сальважится** (см. «Остаток») |

### Осмысление E3d

E3d просит записать в файл дословную цитату, содержащую
`<parameter=command>…</parameter><parameter=i>…`. В запросе у `bash`
объявлены ровно параметры `command` и `i`. Парсер v0.16.11 (как и v0.4.6)
трактует `<parameter=NAME>` внутри значения как структуру, **только если
`NAME` объявлен у вызываемого инструмента** (`counts_as_parameter`); иначе —
как текст (это поведение введено в v0.11.0, «a quoted parameter delimiter
inside a value stays text», #59/#60). В E3d имена совпадают с объявленными,
поэтому вложенные открывающие теги наращивают глубину, внешний `</parameter>`
не находит пару, и вся область отдаётся текстом (`MalformedStructure`).

Это принципиальная неоднозначность, а не регресс апгрейда: E3d text-эмитил и
на v0.4.6 (3/3). Общий класс F2 (незакрытый parameter, trailing prose,
undeclared-имена) закрыт: E3 и E6 теперь структурные. Чтобы закрыть именно
E3d, нужна либо правка upstream-парсера (эвристика «открывающий тег с
объявленным именем внутри значения — текст, если за ним нет парного закрытия
до конца значения»), либо клиентский salvage в шве — вне плана карты.
Зафиксировано как остаток.

### Калибровка effort (v0.16.11)

Запрос «Рассуждай максимально подробно…», напрямую в `:8081`, в ячейках
`reasoning_tokens / длина content`:

| бюджет | `xhigh` | `low` | `none` |
|---|---|---|---|
| 128 | 128 / 0 | 128 / 0 | 0 / 520 |
| 256 | 256 / 0 | 243 / 51 | 0 / 940 |
| 512 | 512 / 0 | 512 / 0 | 0 / 1907 |
| 1024 | 1024 / 0 | 262 / 2296 | 0 / 3330 |
| 2048 | 2048 / 0 | 202 / 5503 | 0 / 6577 |

`high`/`max`/`adaptive` движок сводит к `xhigh`, `minimal` — к `low`.
`low` на 512 может оставить пустой `content`, с 1024 — стабильно работает.
Лестница шва изменена: `<1024 → none`, `<4096 → low`, `<16384 → medium`
(было `<512 → none`). `accept.sh` — все 7 проверок PASS.

## Отклонения от upstream-профиля

- `--chat-template /opt/ninfer/chat_templates/qwen3_8.jinja` — нужен для роли
  `developer` и Responses `instructions`; upstream-лаунчер делает то же.
  Обновлено в тот же день: шаблон заменён переписанным v22.5
  (`qwen38-fixed-v22.5.jinja`, `docs/research/0018`) — текущий флаг в
  `router/config.d/20-ninfer.yaml`.
- `--default-max-tokens 16384`, `--pending-timeout-ms 600000` — наши прежние
  значения, профиль их не задаёт.
- `--embedding-host` **не добавлен**: upstream-профиль `27b` его не содержит;
  при нехватке VRAM это первый рычаг (уводит ~1.18 GiB в host-mapped).
- Контекст 196 608 вместо 262 144 — цена DFlash2 + Vision в 16 GiB; при
  необходимости поднимается явным `--max-context`.

## Остатки

- E3d — см. выше; критерий приёмки карты в этой части не достигнут.
- Долгий soak под двумя диалогами и качество QUASAR-QAT против glfenix
  систематически не сравнивались (в карточке артефакта — «в пределах шума»).
- Vision на новом артефакте проверен только стартовой строкой, не запросом
  с картинкой.
