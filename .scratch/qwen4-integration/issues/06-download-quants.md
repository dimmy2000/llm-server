# Task: скачать артефакты Qwen4-35B-A3B в /opt/models/

Status: resolved
Type: task
Blocked by: 05

## Question

(AFK) Скачать артефакты, зафиксированные решением тикета 05, в `/opt/models/`
с именованием по решению (конвенция `<Model>-<Format>`), и задокументировать
результат.

Требования:

- Скачивание только по URL+SHA-256 из инвентаризации 04 (hf download / curl
  с проверкой хеша); размер сверить с таблицей 04.
- Никаких docker-операций, ни одного запуска движка, никаких изменений
  прод-стека (жёсткое ограничение карты).
- В Answer: таблица «путь | класс | размер | SHA-256 | OK/FAIL», список
  недокачавшихся/несовпавших (если будут) с причиной.

Resolved when: файлы на месте и проверены, Answer заполнен.

## Answer

Скачано и проверено: **22 файла, 282.0 GB (282 005 813 410 байт)**, недокачавшихся/несовпавших — нет.
Проверка двукратная: (1) пофайлово скачёр-скриптом при каждом готовом файле;
(2) финальная независимая проходка `sha256sum` + размер по `scripts/manifest.txt`
(22/22 VERIFIED, 0 остаточных `.part`).

Сроки: старт 2026-12-05 16:28, пауза по решению владельца (~18:00,
скачано 61.2 GB из 22 файлов), возобновление 20:47 (перезагрузка машины
между), `DONE ok=22 fail=0` — 2026-12-06 02:09. Скорость линии ~10 МБ/с
(3 и 6 параллельных соединений — одинаково: потолок линка, не CDN).

Движки не запускались, docker-операций не было, прод-стек не тронут
(жёсткое ограничение карты соблюдено). Инструменты:
`scripts/download-qwen4.sh` + `scripts/manifest.txt` (curl с resume,
параллелизм 6, re-runnable), лог — `../downloads.log`.

| Путь (относительно /opt/models/) | Класс | Размер (GB) | SHA-256 | Статус |
|---|---|---|---|---|
| `Qwen4-35B-A3B-Basalt/Qwen4-35B-A3B-NVFP4.basalt` | NVFP4 (.basalt) | 46.2 | `40f7b2c0449eef1bc0d4002776a88d307df57a3ed9e11b0bddf198e9a153dee9` | OK |
| `Qwen4-35B-A3B-Strata/Qwen4-35B-A3B-Ultra.strata` | strata-pack (NVFP4-класс) | 28.1 | `63c6473c4e561457590e9b209ad6b0366011a60fdec12f6d74781e2bb2205438` | OK |
| `Qwen4-35B-A3B-Strata/Qwen4-35B-A3B-Balanced.strata` | strata-pack (NVFP4-класс) | 22.6 | `8f2ee55fe78b42653909e2d21caa8a120e7e9cf055b4af30506b2beca1340be7` | OK |
| `Qwen4-35B-A3B-Strata/Qwen4-35B-A3B-PLE-Q8_0.gguf` | PLE-таблица Q8_0 | 21.8 | `d40e5a44c5859d1a9c215c219feb1108d212898f8f3b74565703e3147d7bbf56` | OK |
| `Qwen4-35B-A3B-Strata/Qwen4-35B-A3B-PLE-Q4.gguf` | PLE-таблица Q4 | 11.5 | `2d98fe1c307fa80497dfc5e10ac47afddee0154a210f420431fe51831cda2c60` | OK |
| `Qwen4-35B-A3B-Strata/Qwen4-35B-A3B-Vision.strata` | vision-проектор | 0.9 | `950cf1924f70cc7022d77a8608e2530441c877c4668095571392ded39f2005b0` | OK |
| `Qwen4-35B-A3B-Strata/Qwen4-35B-A3B-MTP.strata` | MTP | 0.4 | `a88c15d27b271bb379ff03755c49bea761d5c17ec55ddb0b3ef36e1a3eebcbc2` | OK |
| `Qwen4-35B-A3B-Strata/Qwen4-35B-A3B-Loop.safetensors` | loop-веса | 0.15 | `072faae7c344eaa807fa19c0e6c2a1d87bec7503452f5403be75d05e2210b7f2` | OK |
| `Qwen4-35B-A3B-Strata/SHA256SUMS.txt` | метаданные | 752 B | `bcde20569506c95754e14eb7d5083e628531567427406fd3f35200eb53fcb4b0` | OK |
| `Qwen4-35B-A3B-Strata/tokenizer/` (5 файлов: `tiktoken.model`, `tokenizer.json`, `tokenizer_config.json`, `chat_template.jinja`, `generation_config.json` + `SHA256SUMS.txt`) | токенайзер | 18.2 MB | см. `SHA256SUMS.txt` обоих уровней (сверены) | OK |
| `Qwen4-35B-A3B-GGUF/UD-Q8_K_XL/Qwen4-35B-A3B-UD-Q8_K_XL-00001-of-00002.gguf` | Q8 (Q8_K_XL), веса+MTP | 40.5 | `fd55f4db710a8b485d1cbc9fdf251e3e66291c23b97c7215cd97f327687fa9c7` | OK |
| `Qwen4-35B-A3B-GGUF/UD-Q6_K_XL/Qwen4-35B-A3B-UD-Q6_K_XL-00001-of-00002.gguf` | Q6 (Q6_K_XL), веса+MTP | 30.5 | `078773c03d4bbedf5461189204de507bb064c3b6e4cfab6b5b3a24a6d53e7b8d` | OK |
| `Qwen4-35B-A3B-GGUF/UD-Q4_K_XL/Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf` | Q4 (Q4_K_XL), веса+MTP | 24.7 | `c70ce391c1a6bb464837e52c5c5648292cb48b7ab38fb01b2238ed0676b97cb8` | OK |
| `Qwen4-35B-A3B-GGUF/UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf` | Q4 (IQ4_XS), веса+MTP | 20.5 | `513d029c8c267ee07c9d6742dd9958629bb73d4046604524ce3a6734b813120c` | OK |
| `Qwen4-35B-A3B-GGUF/engram/Qwen4-35B-A3B-engram-Q8_0.gguf_file` | engram-таблица Q8_0 (для 6/8-бит) | 21.8 | `0d6fdae2bf06db3dc0275cc307f147b2b4f74d0c1406f22713a6ee45ce4e31ec` | OK |
| `Qwen4-35B-A3B-GGUF/engram/Qwen4-35B-A3B-engram-IQ4_NL.gguf_file` | engram-таблица IQ4_NL (для 1–4-бит) | 11.5 | `da740466adc6ca45106b7bb1612a6f47be3c0079364be382c299aa001287ba2b` | OK |
| `Qwen4-35B-A3B-GGUF/mmproj-BF16.gguf` | vision-проектор | 0.9 | `db3ccef727493272bd338ca87a3e186caaf5fe442118de1c561f7e07ac15a70e` | OK |

Примечание: per-квантовые engram-шарды `00002-of-00002` скачивались только
внутри квантов, где это решение 05 предписывало (нигде — отдельно):
GGUF-кванты содержат лишь файл 1 (веса+MTP), вторая половина — общие
таблицы `engram/` (решение 05: пер-квантовые шарды не скачиваются,
побайтово идентичны таблицам в пределах класса; для запуска —
`--ple`/копия как `00002`, вопрос следующей карты).
