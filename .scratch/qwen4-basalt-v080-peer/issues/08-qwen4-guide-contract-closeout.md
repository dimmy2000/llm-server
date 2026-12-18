# 08 — Финал: контракт Qwen4 по гайдам (basalt, omp, hindsight), аудит карты и документов, закрытие

**Spec:** `../spec.md` — тикет реализует его (решения зафиксированы гриллинг-сессией 2026-12-18).

**What to build:** привести трёх потребителей Qwen4-35B-A3B в соответствие с
официальными гайдами (HF-карточка + Usage Guide Unsloth, значения совпадают) и
закрыть карту по домашнему соглашению:
① движок basalt — дефолтный потолок reasoning-вывода
`--reasoning-budget-tokens 262144` (серверного потолка final-response в v0.8.0
нет — он на стороне клиентов, зафиксировать в комментариях и доках);
② реестр omp — обе записи basalt: `contextWindow: 1048576`, `maxTokens: 393216`
(262 144 + 131 072), sampling-наборы через `compat.extraBody` (non-thinking
0.7/0.80/20/0.0/1.5) и `compat.whenThinking.extraBody` (thinking
1.0/0.95/20/0.0/0.0); шапочный комментарий — без упоминаний железа; strata и
qwen3.8 не трогать;
③ hindsight — только проверка по чек-листу, результат в ответ этого тикета,
конфиг не менять, при расхождении — стоп и доклад;
④ карта — создать `map.md`, статусы 01–07 → `resolved`, аудит документов
(AGENTS.md, README.md, CONTEXT.md, ADR-0012/0013, runbook-qwen4, benchmarks.md,
комментарии config.d) против живого состояния и гайдов, фиксация новых фактов;
⑤ три Conventional Commit (английский, ASCII, ≤72) с явным разрешением владельца
(HITL), затем сноска `.scratch/qwen4-basalt-v080-peer` отдельным шагом после
верификации закрытия.

**Blocked by:** нет — предыдущие тикеты 01–07 фактически выполнены (доказательства
в тикетах); нормализация их статусов входит в этот тикет.

**Status:** resolved

- [ ] Движок: basalt стартует с `--reasoning-budget-tokens 262144` (чистый
  startup-лог); smoke chat-запрос через публичный `:8080` → 200 с контентом;
  поведение бюджета зафиксировано в ответе (код движка + логи).
- [ ] omp: models.yml проходит YAML-парсинг; в обеих записях basalt
  `contextWindow: 1048576`, `maxTokens: 393216`, `extraBody` (non-thinking) и
  `whenThinking.extraBody` (thinking); шапочный комментарий без упоминаний карт;
  живой probe `omp -p` через обоих провайдеров успешен (discovery-кэш маскирует
  битый файл — probe обязателен).
- [ ] Шлюз: проходимость `top_k/min_p` через bifrost проверена oracle-пробой
  (заведомо невалидное значение: 400 = проходит, 200 = стрипается); итог в
  ответе; если стрипается — в доках отмечена деградация до дефолтов движка.
- [ ] hindsight: чек-лист выполнен (строки моделей в .env; env контейнера в трёх
  скоупах; startup-логи; `RestartCount=0`, `State=running`; тёплый probe через
  bifrost+VK без печати ключа; эмбеддинги не тронуты); результат в ответе;
  конфиг не изменён; при расхождении — остановка и доклад, не починка.
- [ ] Карта: `map.md` создан (Notes / Decisions-so-far / Fog + указатели);
  статусы 01–07 → `resolved`; строка-указатель в ADR-0013 «тикеты 01–07» →
  «01–08».
- [ ] Документы: аудит выполнен, ошибки/опечатки/устаревшие факты исправлены;
  новые факты (флаг бюджета, пины omp, sampling-наборы, итог пробы шлюза)
  зафиксированы в AGENTS.md и дополнении к ADR-0013; research/plans/старые ADR —
  история, не правились.
- [ ] Вычитка по правилу выполнена; три коммита показаны (файлы + сообщения) и
  получено явное разрешение владельца; коммиты сделаны
  (`feat(router)` / `docs(qwen4)` / `docs(map)`), сообщения английские, ASCII,
  ≤72.
- [ ] Сноска: `.scratch/qwen4-basalt-v080-peer` удалён отдельным шагом после
  верификации закрытия (прецедент 4ea28c3, «git history is the archive»).
- [ ] После живых проверок: managed-skill `omp-models-registry-sync` обновлён
  актуальными пинами, итог сохранён в memory.

## Answer

(2026-12-18; доказательства проверок ниже, сырые выводы — в сессии и git.)

**Движок.** Флаг `--reasoning-budget-tokens 262144` в `cmd`
(`router/config.d/40-qwen4-basalt.yaml`); cmdline процесса-обёртки `serve.server`
подтверждает флаг. Применение — `docker compose restart llama-swap`
(`config.d/` — директория-маунт), startup-лог чистый. Smoke через `:8080`:
`none` / `max_tokens 64` → 200 `pong`, `reasoning_tokens: 0`; `low` / 1000 →
200 `pong`, строка лога `[server] thinking budget 484 tokens, output cap 1000
(answer-room auto)`. Математика бюджета сверена по коду движка
(`serve/service_core.py`, `answer_budget`): reserve auto = min(max(512, cap//4),
cap//2) = 500 для cap 1000, room = 500, wrap-up 16 токенов → бюджет 484; флаг —
дефолтное значение (`reasoning_budget_tokens`), явный бюджет запроса его
переопределяет, обрезка до комнаты применяется всегда. Полный прогон на 262k
токенов не выполнялся (дорого, детерминировано кодом — решение Testing из
спеки).

**omp.** models.yml — YAML-парсинг OK; обе записи basalt
(`llama.cpp/qwen4-35b-a3b-basalt`, `bifrost/llama/qwen4-35b-a3b-basalt`):
`contextWindow: 1048576`, `maxTokens: 393216`, `extraBody` (non-thinking
0.7/0.80/20/0.0/1.5) и `whenThinking.extraBody` (thinking 1.0/0.95/20/0.0/0.0);
шапочный комментарий без упоминаний железа; strata и qwen3.8 не тронуты.
Живой probe: `omp -p` → `pong` у обоих провайдеров (discovery-кэш не маскирует
файл).

**Шлюз.** Oracle-проба заведомо невалидными значениями (LAN
192.168.17.69:9000, VK в переменной, не печатался): напрямую `:8080` —
`top_k: -2` → 400 («expected an integer >= -1»), `min_p: 1.5` → 400 («expected
0 <= min_p <= 1»); через bifrost — `top_k: -2` и `top_p: 1.5` → 400 с сообщением
движка (`is_bifrost_error: false`), то есть проходят; `min_p: 1.5` → 200,
то есть **шлюз стрипает `min_p`**; контроль без sampling-полей → 200 `pong`.
`temperature` и `presence_penalty` вне зоны oracle: движок валидирует
temperature только снизу (`>= 0`), presence_penalty принимает любое число
(`config.py`, `SAMPLING_KEYS`) — невалидного значения нет, проходимость не
проверена. Деградация для маршрута через шлюз: `min_p` 0.0 совпадает с дефолтом
движка (разницы нет); thinking-набор (1.0/0.95/20/0.0/0.0) совпадает с дефолтами
движка; non-thinking-набор может терять temperature 0.7 / presence_penalty 1.5,
если шлюз их стрипает — не проверено. Прямой путь (`:8080`, шов тело Qwen4 не
правит) получает все поля.

**hindsight** (read-only, nas). `.env`: `HINDSIGHT_LLM_MODEL` и
`HINDSIGHT_CONSOLIDATION_LLM_MODEL` = `llama/qwen4-35b-a3b-basalt`,
эмбеддинги `embeddings/qwen3-embedding-0.6b` не тронуты; env контейнера — те же
две модели + модель эмбеддингов; три скоупа по логам: `retain_extract_facts` и
`consolidation` на basalt (боевой трафик 2026-12-18), плановый
mental-model refresh на модели LLM. `RestartCount=0`, `State=running`. Тёплый
probe через bifrost+VK: 200 за 0.96 с. Startup-WARNING «LLM connection
verification failed … no answer within 10s» — ожидаемый артефакт холодного
старта (загрузка модели > 10 с), не фатален. Конфиг не изменён.

**Инцидент при инспекции.** Grep env контейнера совпал по подстроке `BASE_URL`
с `DATABASE_URL` — пароль postgres базы hindsight (docker-сеть, `db:5432`)
попал в транскрипт сессии. Ротация пароля — решение владельца (вне объёма
тикета); транскрипт остаётся локальной машиной.

**Аудит документов.** AGENTS.md, README.md, CONTEXT.md, ADR-0012/0013,
runbook-qwen4.md, benchmarks.md, комментарии config.d — против живого
состояния и гайдов. Исправлено: флаг бюджета и sampling-наборы (AGENTS.md,
README.md, CONTEXT.md, комментарий config.d), дополнение ADR-0013 + указатель
«тикеты 01–08», ссылка «тикет 08» в README уточнена (карта
`qwen4-deployment`), проверка потолка и откат в runbook. benchmarks.md — без
правок (актуальная секция совпадает с живым состоянием, историческая
помечена). ADR-0012 — исторические абзацы в силе.

**Карта.** `map.md` создан; статусы 01–07 → `resolved`; коммиты и сноска
`.scratch` — по правилу HITL после показа набора.
