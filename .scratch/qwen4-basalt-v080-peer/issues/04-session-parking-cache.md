# 04 — Парковка сессий: RAM-кэш 28 GiB / 14 слотов + диск 64 GiB

**What to build:** на хосте создан каталог `/opt/models/cache` и смонтирован в контейнер read-write (при сохранении `/opt/models:/models:ro`). Запуск basalt включает `--conversation-cache-mib 28672`, `--conversation-cache-slots 14`, `--conversation-cache-min-free-mib 10240`, `--conversation-cache-disk-mib 65536`, `--conversation-cache-disk-queue-mib 8192` и `--conversation-cache-dir /opt/models/cache`. Сессии паркуются в RAM и при переполнении/нехватке RAM уходят на диск, а при возврате продолжаются без повторного чтения полного prompt.

**Blocked by:** 03 — Прод-переключение Qwen4-basalt на v0.8.0: peer, nvfp4, два слота.

**Status:** resolved

- [x] `/opt/models/cache` существует на хосте, смонтирован rw в контейнер и используется движком как каталог дискового кэша; дисковые файлы появляются именно там.
- [x] Движок стартует с указанными параметрами кэша; в стартовом логе отражены бюджеты и число слотов кэша.
- [x] Как минимум 6 различных сессий (цель — до 14) переживают парковку и восстанавливаются без повторного prefill: логи/метрики подтверждают restore из кэша и переиспользование KV.
- [x] При переполнении RAM-кэша или нехватке свободной RAM разговор сохраняется на диск и после перезапуска движка восстанавливается с диска без полного prefill.
- [x] Во время парковки и восстановления свободная физическая RAM не опускается ниже 10 GiB; паркованный KV не приводит к росту swap.

## Comments

**2026-12-18 — выполнен.**

### Маунт и конфиг

- На хосте создан каталог `/opt/models/cache` (владелец `dimmy:dimmy`).
- `router/docker-compose.yaml`: добавлен отдельный rw-маунт
  `- /opt/models/cache:/opt/models/cache:rw` при сохранении
  `- /opt/models:/models:ro`; в контейнере `/opt/models` остаётся ro
  (`/models/cache` — `Read-only file system`), а `/opt/models/cache` — rw.
  Проверка `docker inspect llama-swap`: в списке маунтов
  `/opt/models -> /models (ro)` и `/opt/models/cache -> /opt/models/cache (rw)`.
- `router/config.d/40-qwen4-basalt.yaml`: к `cmd` добавлены шесть флагов
  (имена и семантика сверены с `basalt serve --help` и
  `/opt/basalt/data/flags.toml`):

  ```text
  --conversation-cache-mib 28672
  --conversation-cache-slots 14
  --conversation-cache-min-free-mib 10240
  --conversation-cache-disk-mib 65536
  --conversation-cache-disk-queue-mib 8192
  --conversation-cache-dir /opt/models/cache
  ```

- Из-за изменения маунта в `docker-compose.yaml` стек пересоздан командой
  `docker compose up -d --wait --wait-timeout 1800`; образ и версия движка
  не менялись (basalt `v0.8.0` из тикета 03).

### Старт движка и подтверждение параметров

Командная строка процесса `basalt` в контейнере содержит все шесть флагов
(`--conversation-cache-mib 28672 --conversation-cache-slots 14
--conversation-cache-min-free-mib 10240 --conversation-cache-disk-mib 65536
--conversation-cache-disk-queue-mib 8192 --conversation-cache-dir
/opt/models/cache`). Стартовая строка в `docker logs llama-swap`:

```text
[server] qwen4-35b-a3b-basalt  peer-reserve=1024MiB kv=nvfp4 ctx=1048576 ple-io=direct ram-reserve=10240MiB ram-cache=28672MiB conversation-cache-slots=14 conversation-cache-min-free=10240MiB disk-cache=65536MiB conversation-cache-disk-queue=8192MiB max-running=2 spec=8 temp=1.0 top_p=0.95 top_k=20 vision=gpu0
```

Лог движка (`~/.cache/basalt/2b6e2668d86e1b56/engine.log` в контейнере):

```text
12-18 08:47:12 basalt serve: conversation cache on disk: /opt/models/cache, 0 conversations of this model (0.00 GiB), budget 65536 MiB, at most 8192 MiB of RAM on their way to it, indexed in 2 ms
```

`/metrics` (`http://127.0.0.1:5801/metrics`) подтверждает бюджеты:
`engine.conversation_cache_mib = 28672`, `conversation_cache_slots = 14`,
`conversation_cache_min_free_mib = 10240`, `conversation.disk_budget =
68719476736` (64 GiB). Дисковый ярус пишет файлы
`/opt/models/cache/175c7faebd563255-*.bcs` (владелец `root`, видны на
хосте); индекс движка на момент graceful-остановки — `on disk 33 (8.04 GiB)`;
каталог продолжает заполняться в том числе внешним трафиком.

### Парковка 15 сессий и восстановление из RAM/диска

Проверка через публичный `http://localhost:8080/v1/chat/completions`
(`model=qwen4-35b-a3b-basalt`, `reasoning_effort=none`), 15 сессий
`t04-s01`…`t04-s15` с разными `x-session-id` и длинным системным промптом
(200 строк, `prompt_tokens=10049`, выше порога дискового яруса в 8192 токена).
Во время прогона параллельно шёл внешний трафик (в т.ч. два слота
занимались долгими запросами), поэтому часть строк лога принадлежит внешним
сессиям — цифры ниже относятся к нашим `t04-*`.

- Создание: каждый запрос `prompt_tokens = 10049`,
  `prompt_ms = 634–781 ms` (холодный prefill), `cached_tokens = 0`;
  в лог на каждую сессию:
  `conversation cache: the outgoing conversation of N tokens went to RAM (M MiB) in … ms`.
- По мере серии `parked` вырос 6→14 (пять мест уже занимал внешний трафик);
  начиная с десятой сессии слоты переполнились, и разговоры вытеснялись на
  диск: к `t04-s15` `evictions = 10`, `disk_files = 9`,
  `disk_bytes = 2.42 GiB`. Нехватка RAM как триггер не проверялась отдельно:
  в ходе теста свободной RAM было достаточно, `refused` и `disk_refused_*`
  оставались `0`; ветка переполнения слотов сработала.
- Немедленное продолжение каждой из 15 сессий (тот же системный префикс +
  точный ответ ассистента): **15/15** вернули `cached_tokens = 10044` и
  `prompt_ms = 72–211 ms`; в логе для каждой:
  `conversation cache: read 10044 tokens from disk in 27.0–37.2 ms (0.27 GB of state)`,
  `conversation cache: restored 10044 tokens (live) in … ms; parked=14 bytes=…`,
  `prompt 10068 tokens = 10044 reused + 24 read in … ms`.
  За время этой серии `evictions` вырос 14→35, `disk_files` 13→28
  (`disk_bytes` 3.2→7.0 GiB). Метрики `/metrics`:
  `conversation.disk_restored` вырос 3→18, `disk_read_bytes` 445 MB→3.41 GB.
  Полного prefill нет: считается только хвост 24–25 токенов, `reused=10044`,
  на диске читается `0.27 GB of state`.

### Переполнение на диск, graceful-перезапуск и восстановление после рестарта

- Остановка движка: `POST http://127.0.0.1:8081/api/models/unload/qwen4-35b-a3b-basalt`
  → `200 OK` за 1.7 s. В логе движка:
  `conversation cache: 2 conversations written to disk at exit in 116 ms; on disk 33 (8.04 GiB); since the start written 33 (8.04 GiB, 9.01 GiB with the shared files they reuse), read back 21 (3.52 GiB), evicted 0, dropped 0`.
  По счётчику движка `disk_files` перед unload был 31, после сброса на
  диск — `on disk 33 (8.04 GiB)`. Незавершённые внешние запросы к basalt при
  этом получили `502` (ожидаемо).
- Новый запрос поднял движок заново; стартовый лог нового процесса:
  `conversation cache on disk: /opt/models/cache, 33 conversations of this model (8.04 GiB), budget 65536 MiB, at most 8192 MiB of RAM on their way to it, indexed in 11 ms`.
- Все 15 сессий восстановлены и после рестарта: **15/15** `cached_tokens =
  10044`; в логе `conversation cache: read 10044 tokens from disk in
  27.3–38.9 ms (0.27 GB of state)` и
  `prompt 10068–10069 tokens = 10044 reused + 24–25 read in … ms`.
  `prompt_ms`: 79.7–283.5 ms (первый запрос s01 после холодного старта —
  623 ms); за серию `disk_restored` вырос 3→21, `disk_read_bytes` 445 MB→3.52 GiB,
  `disk_files` 33→40. Запрос s01 ждал в очереди 224.6 s: сразу после unload
  внешний запрос на Strata запустил холодный старт Strata (загрузка
  24.61 GiB экспертов) вперёд запроса к basalt; после старта basalt
  восстановление с диска прошло штатно.
  Вывод: полного prefill после перезапуска движка нет — 10044 токена взяты
  с диска.

### RAM и swap

Фоном снимался `/proc/meminfo` раз в секунду (1027 сэмплов,
11:46:19–12:03:25 локального времени):

- базово до теста: `MemAvailable` 34.83–34.88 GiB, swap used 5.57 GiB
  (уже занят до теста);
- окно создания и немедленного восстановления basalt
  (11:50:16–11:54:12): `MemAvailable` минимум **30.95 GiB**;
- окно рестарта и восстановления после unload (11:57:49–12:03:00):
  `MemAvailable` минимум **29.65 GiB**;
- swap used за весь тест: 5.32–5.57 GiB (максимум равен исходному 5.57 GiB,
  роста нет; минимум свободного swap 2.43 GiB = исходный).
- Оговорка: в интервале ожидания очереди (11:54:42–11:55:07) общий
  `MemAvailable` хоста опускался до 6.08 GiB, но это был внешний
  холодный старт Strata (загрузка `experts loaded: 24.61 GiB` в RAM и
  10.15 GiB кэша экспертов в VRAM), а не парковка/восстановление basalt:
  движок basalt в этот момент был уже остановлен. Кэш разговоров basalt
  в свои окна работы держал `MemAvailable` ≥ 29.65 GiB при пороге
  `--conversation-cache-min-free-mib 10240` (10 GiB).

### Изменённые файлы

- `router/docker-compose.yaml` — rw-маунт `/opt/models/cache`.
- `router/config.d/40-qwen4-basalt.yaml` — шесть флагов conversation-cache
  и комментарий о парковке сессий.
- `/opt/models/cache` (хост) — созданный каталог дискового яруса.

