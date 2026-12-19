# Установка NVIDIA-драйвера и nvidia-container-toolkit

Выполнялось на:
- Ubuntu 26.04 LTS (kernel 7.0.0-27-generic)
- GPU: 2 × NVIDIA GeForce RTX 5070 Ti (Blackwell, sm_120), по 16 GB VRAM
- NVIDIA driver 595.84, CUDA API 13.2
- Docker 29.7.2, Compose v5.4.0


## Установка NVIDIA-драйвера

`ubuntu-drivers` определил для RTX 5070 Ti ветку 595 как `recommended` (поддержка
Blackwell / sm_120). Ставим open-variant — именно его рекомендует `ubuntu-drivers`.

- Проверяем доступные драйверы для оборудования:

```bash
ubuntu-drivers devices
```

- Обновляем индексы пакетов:

```bash
sudo apt update
```

- Устанавливаем рекомендованный драйвер (`-open` вариант):

```bash
sudo DEBIAN_FRONTEND=noninteractive apt install -y nvidia-driver-595-open
```

- DKMS собрал модули под текущее ядро `7.0.0-27-generic`. Проверяем, что модуль
  подгрузился без перезагрузки (на безголовом сервере обычно подхватывается сразу):

```bash
modinfo nvidia | head -5
```

- Проверяем наличие device-нод и состояние GPU:

```bash
ls /dev/nvidia*
nvidia-smi --query-gpu=name,driver_version,memory.total --format=csv
```

Ожидаемый результат: обе GPU видны, версия драйвера относится к ветке 595,
`CUDA Version` не ниже требуемой образом, объём VRAM определяется корректно.
Перезагрузка в нашем случае не потребовалась —
если `nvidia-smi` после установки пустой, выполняем `sudo reboot`.

- Проверяем топологию двух GPU:

```bash
nvidia-smi topo -m
nvidia-smi topo -p2p r
```

В текущей машине GPU соединены через PCIe Host Bridge (`PHB`), а P2P
помечен `CNS`. Исторически это проверялось на профиле vLLM (tensor
parallelism 2 через NCCL с `NCCL_P2P_DISABLE=1`; профиль удалён, ADR-0009);
P2P-патч ставился ради NInfer TP=2 (выведен ADR-0014). Текущий движок —
basalt peer; документированного требования P2P к нему нет.

## Установка nvidia-container-toolkit

Контейнерный runtime, который пробрасывает GPU в Docker. Источник — официальный
репозиторий NVIDIA (не Ubuntu archive).

- Добавляем GPG-ключ репозитория NVIDIA:

```bash
curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey \
  | sudo gpg --dearmor -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
```

- Подключаем стабильный apt-репозиторий с привязкой к ключу через `signed-by`:

```bash
curl -s -L https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list \
  | sed 's#deb https://#deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg] https://#g' \
  | sudo tee /etc/apt/sources.list.d/nvidia-container-toolkit.list
```

- Обновляем индексы и ставим пакет:

```bash
sudo apt update
sudo DEBIAN_FRONTEND=noninteractive apt install -y nvidia-container-toolkit
```

- Регистрируем runtime `nvidia` в конфигурации Docker (`/etc/docker/daemon.json`)
  и перезапускаем демон:

```bash
sudo nvidia-ctk runtime configure --runtime=docker
sudo systemctl restart docker
```

- Проверяем, что runtime появился:

```bash
docker info | grep -iA3 Runtimes
```

Ожидаемый вывод содержит `nvidia` в списке: `Runtimes: io.containerd.runc.v2 nvidia runc`.

## Проверка проброса GPU в контейнер

Финальная проверка: тестовый контейнер должен видеть GPU через `--gpus all`.

- Пробный запуск контейнера с пробросом GPU (тянет `ubuntu:latest`, если нет локально):

```bash
docker run --rm --gpus all ubuntu nvidia-smi
```

- В выводе должны быть: та же версия драйвера (595.84), та же модель GPU
  (RTX 5070 Ti) и корректный объём VRAM. Если `--gpus all` ругается на
  `could not select device driver` — `nvidia-ctk runtime configure` не применился
  или Docker не перезапущен.

## Итог

| Компонент | Версия |
|---|---|
| NVIDIA driver | 595.84 (`nvidia-driver-595-open`) |
| CUDA (из драйвера) | 13.2 |
| nvidia-container-toolkit | 1.19.1 |
| Docker runtime | `nvidia` зарегистрирован |
| Тестовый контейнер `--gpus all` | проходит |

Актуальность: на 2026-12-05 драйвер хоста сменился — патченные open-модули
`615.71.09-p2p` (host-built; ADR-0005, `docs/NVIDIA_P2P.md`), штатный
`nvidia-driver-595-open` заменён; таблица выше — историческая установка.

## Требования роутера

Роутер (`router/`, llama-swap + basalt v0.8.0, образ
`llm-server/router:v265-basalt0.8.0`) рассчитан на NVIDIA GPU с 16+ ГиБ VRAM
и использует обе RTX 5070 Ti: basalt идёт в peer-режиме — main на GPU0,
peer на GPU1 (main ~13.5 ГиБ, peer ~13 ГиБ VRAM и ~6.1 ГиБ RAM).

Одна из GPU обслуживает графическую сессию и может занимать около 1 ГиБ
VRAM. Под пиковой нагрузкой на GPU1 должно оставаться не менее 512 MiB
физически свободной памяти (красная линия, `docs/runbook-qwen4.md`).

Роутер поднимается всегда (без compose-профилей):

```bash
docker compose up -d --wait --wait-timeout 1800
```

Профиль vLLM и бэкенд llama.cpp из этой секции удалены (ADR-0009):
параметры vLLM и замеры — в git-истории, ADR-0009 и `docs/research/`.
