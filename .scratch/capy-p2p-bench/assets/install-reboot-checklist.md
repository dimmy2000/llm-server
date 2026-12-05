# Чек-лист включения P2P: установка модулей, reboot, верификация, откат

Статус: **подготовлен, НЕ выполнен**. Шаги 1–4 выполняет только пользователь
после отдельного согласования ребута (тикет 03). Тикет 02 не ставил модули, не
трогал GRUB и не перезагружал хост.

## Исходное состояние (зафиксировано 2026-12-05)

- Ядро `7.0.0-44-generic`, драйвер `615.71.09`, `/proc/cmdline` уже содержит
  `amd_iommu=on iommu=pt` — **GRUB менять не нужно**.
- Загруженные модули — apt-ваниль:
  `/lib/modules/7.0.0-44-generic/kernel/nvidia-615-open/nvidia*.ko`
  (`modprobe --show-depends nvidia` резолвится сюда), topo `GNS`, capy-flash
  пишет `p2p off (host-staged copies)` / `mailbox`.
- Бэкап текущих (apt) модулей:
  `/opt/nvidia-615.71.09/module-backups/7.0.0-44-preinstall-20261205-035917/`
  (пять `.ko` + `sha256sums.txt`, путь продублирован в
  `assets/preinstall-backup-path.txt`).
- Собранные патченные модули (не установлены):
  `/opt/nvidia-615.71.09/open-gpu-kernel-modules-615.71.09-p2p/kernel-open/nvidia*.ko`,
  VERMAGIC `7.0.0-44-generic`, sha256 — в
  `assets/built-modules-7.0.0-44.txt`.
- В дереве исходников применён патч `assets/cxl44-header-presence.patch`:
  из `kernel-open/header-presence-tests.mk` убрана строка `cxl/cxl.h` — в
  headers 7.0.0-44 этот header больше не определяет `struct cxl_dev_state`,
  из-за чего сборка 615.71.09 падала. CXL на GeForce не используется; на
  7.0.0-38 этого define тоже не было.

## 1. До ребута — установка

```bash
# 0) остановить контейнеры (окно ребута)
docker compose down --remove-orphans

# 1) убрать apt-модули с пути резолвинга, чтобы после depmod грузились
#    патченные модули из kernel/drivers/video (как в тикете 04 карты p2p-5070ti)
STAMP=$(date +%Y%m%d-%H%M%S)
sudo mkdir -p /opt/nvidia-615.71.09/module-backups/7.0.0-44-apt-moved-$STAMP
sudo mv /lib/modules/7.0.0-44-generic/kernel/nvidia-615-open/nvidia*.ko \
        /opt/nvidia-615.71.09/module-backups/7.0.0-44-apt-moved-$STAMP/

# 2) собрать и установить (скрипт сам бэкапит то, что лежит в drivers/video;
#    там сейчас пусто — наш бэкап выше, поэтому он важен)
sudo scripts/nvidia-p2p/rebuild-modules.sh -k 7.0.0-44-generic --install

# 3) ворота перед ребутом: VERMAGIC + резолвинг
for m in nvidia nvidia-modeset nvidia-drm nvidia-uvm nvidia-peermem; do
  modinfo -F vermagic /lib/modules/7.0.0-44-generic/kernel/drivers/video/$m.ko
done
modprobe --show-depends nvidia   # ожидается kernel/drivers/video/nvidia.ko
find /lib/modules/7.0.0-44-generic -name 'nvidia*.ko' -print
```

Если между подготовкой и установкой дерево исходников было очищено/
переклонировано, перед `--install` наложить патч заново:
`git -C /opt/nvidia-615.71.09/open-gpu-kernel-modules-615.71.09-p2p apply
.scratch/capy-p2p-bench/assets/cxl44-header-presence.patch`.

## 2. Ребут — только после согласования

```bash
sudo reboot
```

## 3. После ребута — верификация(driver + data + engine)

```bash
uname -r                                   # 7.0.0-44-generic
grep -o 'amd_iommu=on iommu=pt' /proc/cmdline
nvidia-smi                                 # 615.71.09, обе карты, GPU1 live
modinfo -F filename nvidia                 # .../kernel/drivers/video/nvidia.ko
scripts/nvidia-p2p/p2p-verify.sh           # PASS: topo OK/OK, BAR1 16384, simpleP2P, dmesg
sudo dmesg | grep -iE 'Xid|NVRM|CUDA'      # пусто
nvidia-smi topo -p2p r/w                   # OK / OK
```

Движок (строка старта capy-flash) — поднять стек и сделать один запрос:

```bash
docker compose up -d --wait --wait-timeout 1800
curl -s http://localhost:8080/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{"model":"qwen3.8-27b","messages":[{"role":"user","content":"hi"}],"max_tokens":8}'
docker compose logs llama-swap | grep -iE 'p2p|all-reduces'
```

Ожидается `p2p on` и `captured all-reduces: copies` вместо
`p2p off (host-staged copies)` / `mailbox`. Только после этого запускать
тикет 04 (прогон p2p on) — до верификации данные не считаются корректными.

## 4. Откат (если верификация не прошла или A/B решил «не держать»)

Откат только драйверной части, GRUB не трогаем (параметры iommu были и до
изменения):

```bash
docker compose down --remove-orphans
sudo rm -f /lib/modules/7.0.0-44-generic/kernel/drivers/video/nvidia*.ko
sudo cp /opt/nvidia-615.71.09/module-backups/7.0.0-44-preinstall-20261205-035917/nvidia*.ko \
        /lib/modules/7.0.0-44-generic/kernel/nvidia-615-open/
sudo depmod -a 7.0.0-44-generic
modprobe --show-depends nvidia     # ожидается kernel/nvidia-615-open/nvidia.ko
sudo reboot
```

После ребута: `nvidia-smi topo -p2p r/w` = GNS, `p2p-verify.sh` FAIL по topo
(это нормальная точка «до»), движок снова пишет `p2p off` / `mailbox`.

Полный откат по `docs/NVIDIA_P2P.md` использует пути ядра `7.0.0-38` и
`/etc/default/grub.bak-p2p-20261010` — для текущего ядра 7.0.0-44 следует
руководствоваться путями из этого чек-листа; терминальный откат на apt-драйвер
в плане карты не рассматривается.
