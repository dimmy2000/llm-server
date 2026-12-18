# 01 — Новый NVFP4-пак на хосте, старый артефакт не тронут

**What to build:** официальный NVFP4-пак Qwen4-35B-A3B (34.4 ГБ, SHA-256 `09bc931b1a7b8e2544fcc2b9d8c567f72e778fd4b4cbad0d7c21f7a74e3d07c0`) загружен на хост в отдельный каталог `/opt/models/Qwen4-35B-A3B-Basalt-20261215/` и доступен контейнеру через существующий ro-маунт `/opt/models:/models:ro`. Старый 46.2 ГБ пак и остальные артефакты остаются нетронутыми; удаление старых файлов в этот тикет не входит.

**Blocked by:** нет — можно начинать сразу.

**Status:** resolved

- [x] Новый `Qwen4-35B-A3B-NVFP4.basalt` (34.4 ГБ) лежит в отдельном каталоге под `/opt/models`, не совпадающем с путём старого файла.
- [x] SHA-256 нового файла совпадает с `09bc931b1a7b8e2544fcc2b9d8c567f72e778fd4b4cbad0d7c21f7a74e3d07c0`.
- [x] Старый 46.2 ГБ пак и прочие артефакты под `/opt/models` не изменены и не удалены.
- [x] Новый файл читается из контейнера через существующий маунт `/models`.
- [x] Точная команда загрузки и проверки контрольной суммы зафиксирована для воспроизведения.

## Comments

**2026-12-18 — выполнен.**

Источник — официальный пак для basalt из репозитория
`jesdga/Qwen4-35B-A3B-Basalt` (model card: NVFP4 `34.4 GB (32.0 GiB)`,
SHA-256 совпадает с тикетом). Загрузка и проверка:

```bash
mkdir -p /opt/models/Qwen4-35B-A3B-Basalt-20261215
curl -fL -C - --retry 10 --retry-delay 5 --retry-all-errors \
  -o /opt/models/Qwen4-35B-A3B-Basalt-20261215/Qwen4-35B-A3B-NVFP4.basalt \
  'https://huggingface.co/jesdga/Qwen4-35B-A3B-Basalt/resolve/main/Qwen4-35B-A3B-NVFP4.basalt'
echo '09bc931b1a7b8e2544fcc2b9d8c567f72e778fd4b4cbad0d7c21f7a74e3d07c0  /opt/models/Qwen4-35B-A3B-Basalt-20261215/Qwen4-35B-A3B-NVFP4.basalt' \
  | sha256sum -c -
```

Результат:

- размер — `34 384 266 513` байт;
- SHA-256 — `09bc931b1a7b8e2544fcc2b9d8c567f72e778fd4b4cbad0d7c21f7a74e3d07c0`
  (`sha256sum -c -` → `OK`);
- из контейнера `llama-swap` файл виден по пути
  `/models/Qwen4-35B-A3B-Basalt-20261215/Qwen4-35B-A3B-NVFP4.basalt`,
  первые байты — `42 41 53 41 4c 54 4d 46` (`BASALTMF`);
- старый `/opt/models/Qwen4-35B-A3B-Basalt/Qwen4-35B-A3B-NVFP4.basalt`
  (`46 176 601 478` байт) не изменён: те же размер, mtime и inode; рекурсивная
  проверка всех файлов под `/opt/models`, изменённых после начала загрузки,
  нашла только загруженный пак. Остальные артефакты не тронуты.
