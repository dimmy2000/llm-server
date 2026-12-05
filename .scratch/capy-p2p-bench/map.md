# P2P для qwen3.8-27b на capy-flash: включение и A/B-дельта

Type: wayfinder:map
Status: open

## Destination

Включить P2P между двумя RTX 5070 Ti для текущего стека capy-flash v0.16.11
(артефакт QUASAR-QAT) и измерить дельту тем же протоколом llm-bench, что и в
`docs/benchmarks.md`: свежий A/B p2p off → p2p on (prefill 40k/150k/190k,
decode-пробник, parallel 40k c2) плюс quality smoke. Финал — решение «держать
или откатить» по заранее зафиксированным порогам, отчёт `docs/research/0019`
и новая колонка p2p-on в `docs/benchmarks.md`.

## Notes

- Исполняющее усилие: ДА (решение пользователя 2026-12-05). Task-тикеты несут
  подготовку и прогоны; reboot хоста — только по отдельному согласованию с
  пользователем, тикет готовит чек-лист и запрашивает разрешение.
- Факты 2026-12-05 (read-only): ядро `7.0.0-44-generic`, драйвер `615.71.09`,
  `nvidia-smi topo -p2p r/w` = GNS, в логе capy-flash `p2p off (host-staged
  copies)` и `captured all-reduces: mailbox`; GRUB уже содержит
  `amd_iommu=on iommu=pt`. С sudo без пароля, исходники патченной ветки
  `/opt/nvidia-615.71.09/open-gpu-kernel-modules-615.71.09-p2p` и headers
  `7.0.0-44-generic` на месте, `scripts/nvidia-p2p/rebuild-modules.sh` есть.
  Причина выключения — HWE-обновление ядра 38 → 44: патченные модули собраны
  под старое ядро (сценарий `docs/NVIDIA_P2P.md`).
- Референсы: `docs/NVIDIA_P2P.md` (ранбук сборки/ребута/отката),
  `docs/research/0010` (история H1–H12; прежние +18…+26 % prefill сняты на
  NInfer v0.4.6 и не переносятся на текущий стек), `docs/research/0017`
  (текущий движок и артефакт), `.scratch/llm-bench-results/map.md` и
  `issues/05-run-qwen38-27b.md` (протокол и патчи клона), `docs/benchmarks.md`.
- Стек A/B: образ `llm-server/router:v265-capy0.16.11-strata1`, одна модель
  `qwen3.8-27b`; протокол тикета 02 карты llm-bench-results без изменений:
  `DEPTHS=40000,150000,190000`, `RUNS=3` + decode-пробник, parallel 40k
  (solo 2 прогона offset 0 + c2 3 прогона offset 100), `MODEL` всегда явно.
  Thinking выключен скриптами — меряется «сырая» скорость.
- Quality smoke: `ninfer-perplexity` есть в образе (`/opt/ninfer/bin/`); схема
  из `.scratch/p2p-5070ti/issues/05` — railway-филлер (sanity) и реальный
  корпус llama.cpp docs (PPL 2.73 на прежнем стеке). P2P-путь помечен
  «untested» README форка, поэтому скорость без проверки корректности не
  считается результатом.
- Поправка протокола (решение пользователя 2026-12-05, тикет 01): 200k
  заменён на 190k — ctx `qwen3.8-27b` = 196608 (QUASAR-QAT), чанк 200k
  имеет 200 434 токена и не проходит (`context_length_exceeded` и на
  warmup, и на замерных запросах). Чанки 40k/150k/190k пересобраны одним
  проходом `prepare FORCE=1` + `make-chunks` (непересекающиеся диапазоны);
  обе точки A/B используют один и тот же набор. Патч prepare-скрипта —
  `assets/prepare-190k.patch`, логи — `assets/prepare-190k.log` и
  `assets/make-chunks-190k.log`, первая неудачная попытка 200k —
  `assets/run-off/attempt1-200k/`.
- Красные линии: ≥ 512 MiB свободной VRAM на дисплейной GPU1 под нагрузкой,
  без постоянного свопа, `topo -p2p` OK/OK + `simpleP2P` без ошибок, без
  Xid/NVRM в dmesg.
- Пороги отката зафиксированы до прогонов (решение пользователя 2026-12-05):
  возврат на vanilla-модули (p2p off), если верификация не проходит, quality
  smoke деградировал, prefill/decode хуже > 3 % вне шума 3 прогонов либо
  min free VRAM GPU1 < 512 MiB. Порог 3 % не пересматривается после замеров.
- Сырые выходы: `.scratch/capy-p2p-bench/assets/run-off/` и `run-on/`.
- Один тикет за сессию. Скиллы: /grilling и /domain-modeling для решения,
  /diagnosing-bugs при сбоях стенда; /research не требуется — все факты
  локальны.

## Decisions so far

- [Предполётный A/B: baseline p2p off и готовность стенда](issues/01-preflight-baseline.md) —
  точка «до» снята 2026-12-05 чисто (exit=0, cache 0/35, GPU1 min 1475 MiB,
  без свопа/FAIL): prefill 40k/150k/190k = 7054.5/3670.5/3121.9 tok/s при
  TTFT 5.69/40.97/60.85 c; decode 131.5/110.6/102.1 tok/s; parallel 40k
  solo 127.4 → c2 258.4 tok/s суммы потоков (aggregate ×1.01); PPL
  1.0123/2.7562. Протокол поправлен: 200k заменён на 190k (ctx 196608),
  чанки пересобраны, первая попытка — `assets/run-off/attempt1-200k/`.

- [Пересборка патченных модулей под 7.0.0-44](issues/02-rebuild-modules.md) —
  собрано без установки (`exit=0`), VERMAGIC `7.0.0-44-generic` у всех пяти
  `.ko`, живой стек не тронут (topo `GNS`, apt-модули в `nvidia-615-open/`).
  Первая сборка упала из-за `cxl/cxl.h` в новых headers (нет
  `struct cxl_dev_state`); применён минимальный патч conftest-а
  (`assets/cxl44-header-presence.patch`, убрать `cxl/cxl.h` из
  `header-presence-tests.mk`), лог успешной сборки —
  `assets/rebuild-modules-7.0.0-44-cxlfix.log`. Бэкап текущих apt-модулей —
  `/opt/nvidia-615.71.09/module-backups/7.0.0-44-preinstall-20261205-035917/`;
  чек-лист установки/ребута/отката подготовлен, **не выполнен** —
  `assets/install-reboot-checklist.md`.

- [Перезагрузка и верификация P2P](issues/03-reboot-verify.md) — после явного
  разрешения пользователя установлены патченные модули (`--install`, apt-модули
  отдвинуты в `module-backups/7.0.0-44-apt-moved-20261205-040919`), ребут
  выполнен `systemctl reboot -i` (обычный `reboot` заблокирован GNOME-ингибиторами).
  `p2p-verify.sh` PASS: topo r/w OK/OK, BAR1 16384, simpleP2P 26.61 GB/s, dmesg
  чист; стек после `down` поднят вручную `up -d --wait`, `:8080` HTTP 200. Движок
  пишет `p2p on` / `captured all-reduces: copies` / `direct peer copies`;
  GPU1 free 1604 MiB с моделью против 1193–1475 MiB в точке «до», свопа нет.
  Логи — `assets/install-7.0.0-44.log`, `assets/p2p-verify-after-reboot.txt`,
  `assets/post-reboot-snapshot.txt`. Откат не потребовался, путь открыт к тикету 04.

- [A/B: прогон того же канона при p2p on](issues/04-run-p2p-on.md) — точка
  «после» снята 2026-12-05 01:15–01:30 UTC, все 3 запуска `exit=0`, 35/35
  запросов с `cache 0`, без свапов и 4xx/5xx. Prefill 8054.0/3901.5/3291.4
  tok/s (**+14.2/+6.3/+5.4 %** к off) и TTFT 4984/38552/57719 ms
  (−12.4/−5.9/−5.1 %) — прирост вне шума прогонов (диапазоны off/on не
  пересекаются). Parallel 40k: solo aggregate 20.9 (+10 %), c2 aggregate
  21.6 (+13.1 %); PPL побитово совпадает с off
  (1.0123166497701188 / 2.7561648519637), GPU1 min 1618 MiB (off 1475),
  dmesg чист. Decode-пробник численно −9.4/−9.9/−3.7 %, но в пределах
  шума 3 прогонов (sd 6–18 tok/s), и один c2-поток 310.5 tok/s (MTP 74 %)
  раздувает сумму потоков — оба пункта вынесены в тикет 05. Сырцы —
  `assets/run-on/` и `assets/ppl/{ppl-on.log,out-on/}`. Решение «держать или
  откатить» не принято: тикет 05 с пользователем по порогам карты.

- [Дельта и решение: держать P2P или откатить](issues/05-delta-decision.md) —
  решение пользователя 2026-12-05: **держать P2P**. Prefill +14.17/+6.29/+5.43 %
  и TTFT −12.41/−5.90/−5.14 % вне шума 3 прогонов; solo aggregate +10.0 %,
  c2 aggregate +13.1 %; decode −9.45/−9.86/−3.72 % внутри шума (условие
  «хуже > 3 % вне шума» не выполнено); PPL побитово совпал; GPU1 min
  1618 MiB (off 1475), swap 0, dmesg чист, `p2p-verify.sh` на on PASS.
  Пороги отката не сработали. Итог —
  `docs/research/0019-capy-flash-p2p-ab.md` и секция с колонками p2p-on в
  `docs/benchmarks.md`. Опечатка тикета 04 (c2 «123.6 tok/s на поток» против
  164.4 по сырым данным) исправлена в отчёте.

## Not yet specified

- Если дельта окажется нулевой или отрицательной: что делать с патченным
  драйвером для нагрузок вне этой карты (Strata, другие модели) — вопрос
  появится только после решения «держать или откатить».
- Насколько чувствителен прирост к DFlash2/Vision и режиму reasoning
  (новый движок против старого NInfer) — прояснится самими замерами; до них
  вопрос не сформулировать достаточно узко.
- 24-часовой soak под P2P на новом ядре — отдельный тикет только если
  понадобится после основного A/B.

## Out of scope

- Смена версии драйвера или userland (615.71.09 остаётся), смена ядра,
  ослабление `iommu=pt`: карта меняет только сборку модулей под текущее ядро.
- Бенчмарки Strata, llama.cpp, vLLM и любых моделей кроме `qwen3.8-27b`.
- Остатки карты 0017 (E3d, tool-calls, калибровка reasoning, Vision-запрос)
  и правка upstream-парсера.
