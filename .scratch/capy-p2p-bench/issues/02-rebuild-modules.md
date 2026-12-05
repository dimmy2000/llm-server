# Пересборка патченных модулей под 7.0.0-44

Type: task
Status: resolved
Blocked by: 01

## Question

Подготовить включение P2P без изменения работающего стека: собрать патченные
модули aikitoria под текущее ядро `7.0.0-44-generic` **без установки** и
подготовить чек-лист установки/ребута/отката. Что сделать:

1. `scripts/nvidia-p2p/rebuild-modules.sh -k 7.0.0-44-generic` (без
   `--install`) — сборка из
   `/opt/nvidia-615.71.09/open-gpu-kernel-modules-615.71.09-p2p`.
2. Проверить результат: VERMAGIC собранных `nvidia*.ko` совпадает с
   `7.0.0-44-generic`, все пять модулей на месте, лог сборки сохранён в
   `.scratch/capy-p2p-bench/assets/`.
3. Подготовить (но не выполнять!) чек-лист: `sudo rebuild-modules.sh -k
   7.0.0-44-generic --install` → `sudo reboot` → `p2p-verify.sh` → проверка
   строки старта capy-flash → откат на vanilla-модули по
   `docs/NVIDIA_P2P.md`. Указать, где лежит бэкап текущих модулей.

Жёсткое ограничение: **не ставить модули, не трогать GRUB, не reboot** —
перезагрузку хоста делает только пользователь по отдельному согласованию
(следующий тикет). Ответ: пути к собранным модулям/логу, VERMAGIC, готовый
чек-лист и подтверждение, что живой стек не затронут.

## Answer

Сборка под `7.0.0-44-generic` выполнена **без установки** 2026-12-05,
`exit=0`. Модули не ставились, GRUB и `/proc/cmdline` не менялись, ребута не
было: живой стек остался на apt-ванили (`modinfo -F filename nvidia` =
`/lib/modules/7.0.0-44-generic/kernel/nvidia-615-open/nvidia.ko`, topo
`GNS`, capy-flash по-прежнему `p2p off` / `mailbox`).

### Блокер и фикс (hypothesis 1 подтвердилась)

Первый прогон `scripts/nvidia-p2p/rebuild-modules.sh -k 7.0.0-44-generic`
упал (`exit=2`): `common/inc/nv-linux.h:1280: error: field ‘cxlds’ has
incomplete type`. Причина — в headers `7.0.0-44` файл
`include/cxl/cxl.h` стал 337-байтовой заглушкой (`cxl_region_contains_resource`)
и больше не определяет `struct cxl_dev_state`; conftest проверяет только
наличие файла и ставит `NV_CXL_CXL_H_PRESENT`. На 7.0.0-38 этого define не
было. Минимальная правка дерева исходников: убрать `cxl/cxl.h` из
`kernel-open/header-presence-tests.mk` (патч —
`assets/cxl44-header-presence.patch`, применён в
`/opt/nvidia-615.71.09/open-gpu-kernel-modules-615.71.09-p2p`). После
`make clean` и повторной сборки conftest больше не определяет
`NV_CXL_CXL_H_PRESENT`, сборка чистая (только известные objtool «naked return»
и «Skipping BTF» warnings). P2P-патч (ветка `615.71.09-p2p`, HEAD `c8bff54`)
не менялся.

### Результат проверки

- Путь: `/opt/nvidia-615.71.09/open-gpu-kernel-modules-615.71.09-p2p/kernel-open/`,
  пять модулей `nvidia.ko`, `nvidia-modeset.ko`, `nvidia-drm.ko`,
  `nvidia-uvm.ko`, `nvidia-peermem.ko`, свежие (mtime 2026-12-05 03:59 UTC),
  VERMAGIC у всех `7.0.0-44-generic SMP preempt mod_unload modversions`.
- SHA-256 и размеры — `assets/built-modules-7.0.0-44.txt`.
- Логи: `assets/rebuild-modules-7.0.0-44.log` (первая, упавшая сборка),
  `assets/rebuild-modules-7.0.0-44-cxlfix.log` (успешная, `exit=0`).
- Снимок живого стека до установки — `assets/preinstall-state.txt`.

### Бэкап текущих модулей и чек-лист

- Бэкап apt-модулей (пять `.ko` + `sha256sums.txt`):
  `/opt/nvidia-615.71.09/module-backups/7.0.0-44-preinstall-20261205-035917/`
  (путь в `assets/preinstall-backup-path.txt`). Скрипт `--install` бэкапит
  только `/lib/modules/<kver>/kernel/drivers/video/nvidia*.ko`, а сейчас
  модули лежат в `kernel/nvidia-615-open/` — поэтому бэкап создан отдельно.
- Готовый чек-лист (НЕ выполнен): `assets/install-reboot-checklist.md` —
  установка (`--install` + убрать apt-модули с пути резолвинга), ворота
  `modprobe --show-depends` перед ребутом, `sudo reboot`, `p2p-verify.sh`
  (PASS), `topo -p2p r/w` = OK/OK, строка `p2p on` / `captured all-reduces:
  copies` в логе capy-flash, и откат на бэкап при неудаче. GRUB трогать не
  надо: `amd_iommu=on iommu=pt` уже в cmdline.

Тикет 03 (ребут и верификация) остаётся за пользователем по отдельному
согласованию.
