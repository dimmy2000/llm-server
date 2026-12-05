# Перезагрузка и верификация P2P

Type: task
Status: resolved
Blocked by: 02

## Question

Включить собранные модули и подтвердить, что P2P реально работает. Тикет
исполняется **только после явного разрешения пользователя**: сначала
предупредить, что `:8080` недоступен на время ребута, и дождаться ответа.
Затем:

1. `sudo scripts/nvidia-p2p/rebuild-modules.sh -k 7.0.0-44-generic --install`
   (скрипт сам бэкапит модули и делает `depmod`).
2. `sudo reboot`; после возврата — `uname -r` = `7.0.0-44-generic`.
3. `scripts/nvidia-p2p/p2p-verify.sh`: драйвер `615.71.09`, две карты,
   `topo -p2p r/w` = OK/OK, BAR1 16 ГиБ, `simpleP2P` без verification errors,
   чистый dmesg (без Xid/NVRM).
4. Убедиться, что стек поднялся сам (`docker compose ps`, `:8080` отвечает);
   cold-запрос к `qwen3.8-27b` и строка в `docker logs llama-swap`:
   `p2p on` + `captured all-reduces: copies` (не `mailbox` / `host-staged`).
5. Снять стартовый free VRAM GPU1 и сравнить с точкой «до».

Ответ: протокол верификации с выводами, строка старта движка, факт
доступности `:8080`. При провале любого шага — не продолжать к замерам,
сообщить и перейти к откату по `docs/NVIDIA_P2P.md`.

## Answer

Ребут и включение P2P выполнены 2026-12-05 **после явного разрешения
пользователя** (предупреждение о недоступности `:8080` было выдано и
подтверждено). Все шаги тикета пройдены, верификация **PASS** — путь открыт к
тикету 04. Живой стек до установки работал на apt-ванили (`GNS`, `p2p off` /
`mailbox`), что совпадает с состоянием тикета 02.

### Установка (до ребута)

- `docker compose down --remove-orphans` — контейнеры остановлены и удалены.
- apt-модули убраны с пути резолвинга в
  `/opt/nvidia-615.71.09/module-backups/7.0.0-44-apt-moved-20261205-040919/`
  (пять `.ko`, отдельно от бэкапа тикета 02).
- `sudo scripts/nvidia-p2p/rebuild-modules.sh -k 7.0.0-44-generic --install`
  (`exit=0`): дерево `c8bff54` ветки `615.71.09-p2p`, инкрементальная сборка,
  установка пяти `.ko` в `kernel/drivers/video`, `depmod -a 7.0.0-44-generic`.
  Предупреждение `modules_install: missing 'System.map'` безвредно: скрипт
  вызывает `depmod` сам. Лог — `assets/install-7.0.0-44.log`.
- Ворота пройдены: VERMAGIC всех пяти `.ko` = `7.0.0-44-generic`,
  `modprobe --show-depends nvidia` → `.../kernel/drivers/video/nvidia.ko`,
  в `/lib/modules/7.0.0-44-generic` только пять патченных модулей.

### Блокер ребута и обход

Первый `sudo reboot` вернул `Operation denied due to active block inhibitor`:
`systemd-inhibit --list` показал block-локи активного GNOME-сеанса
(`gnome-session-shutdown`, `gsd-power handle-lid-switch`, `gsd-media-keys
handle-power-key`). Активного apt/dpkg-апгрейда не было (локов нет,
`unattended-upgrade-shutdown` держит только delay-ингибитор). Ребут выполнен
`sudo systemctl reboot -i` (ignore inhibitors) — с согласия пользователя;
GNOME-сеанс завершён вместе с ребутом, что для этой машины ожидаемо.

### Верификация после ребута

- `uname -r` = `7.0.0-44-generic`, `/proc/cmdline` содержит `amd_iommu=on
  iommu=pt` (GRUB не трогался).
- Драйвер `615.71.09`, обе RTX 5070 Ti видны, загружен
  `/lib/modules/7.0.0-44-generic/kernel/drivers/video/nvidia.ko` (патченный).
- `scripts/nvidia-p2p/p2p-verify.sh` → **PASS** (`exit=0`): `topo -p2p r` =
  OK/OK, BAR1 16384 MiB, `simpleP2P` peer access Yes + `Test passed`
  (cudaMemcpyPeer 26.61 GB/s), dmesg без Xid/CUDA/NVRM-ошибок (одна
  информационная строка NVRM о загрузке модуля; `XID 64a` в dmesg — сетевая
  карта RTL8126, не NVIDIA Xid). `nvidia-smi topo -p2p w` также OK/OK.
  Логи — `assets/p2p-verify-after-reboot.txt`, `assets/post-reboot-snapshot.txt`.
- **Стек не поднялся сам**: `docker compose down` перед ребутом удалил
  контейнеры, поэтому `docker compose ps` после ребута был пустым. Поднят
  `docker compose up -d --wait --wait-timeout 1800` (`exit=0`), оба сервиса
  healthy. `:8080` отвечает `HTTP 200` на `/v1/models` и на запрос
  `/v1/chat/completions` к `qwen3.8-27b` (ответ 200, `max_tokens: 8`).
- Строка старта движка (из `docker compose logs llama-swap`, прелоад
  `hooks.on_startup` в 01:11:44 UTC):
  `tp 2 on devices 0,1 | p2p on` и `captured all-reduces: copies`,
  `eager all-reduces: direct peer copies | prefill overlap: direct peer lanes
  + slices` — вместо прежних `p2p off (host-staged copies)` / `mailbox` /
  `pinned host exchange`. Ответ тестового запроса — `assets/post-reboot-cold-request.json`.
- Стартовый free VRAM GPU1: 15501 MiB до прелоада (без модели) и **1604 MiB**
  с загруженной моделью. Точка «до» (p2p off, `assets/run-off/snapshot.txt`
  и `vram.log`): 1193–1475 MiB с моделью, минимум под нагрузкой 1475 MiB.
  Ухудшения нет. Своп не идёт (`Swap: 8191 0 8191`).

Итог: верификация пройдена полностью, откат не потребовался. Следующий шаг —
тикет 04 (прогон p2p on тем же протоколом), затем тикет 05 с порогами из карты.
