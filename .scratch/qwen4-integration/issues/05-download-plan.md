# Решение: сравнение движков и выбор артефактов для скачивания

Status: resolved
Type: grilling
Blocked by: 01, 02, 03, 04

## Question

(HITL, с пользователем, /grilling) На основе research-тикетов 01–04 принять
решение по двум вопросам:

1. **Сравнение** (вводный материал, не отдельное решение): таблица
   basalt / strata / llama.cpp × «Qwen4 запускается? (версия, артефакт,
   конфиг) | что нужно для нашего железа (VRAM/RAM, engram, CUDA) | риски».
   Вывод: какой движок (или какие) пригодны сегодня, какой — в работе,
   llama.cpp — подтверждённый fallback.
2. **Список скачивания** (решение): какие конкретно файлы из инвентаризации
   04 скачать в `/opt/models/` в классах NVFP4/Q4/Q6/Q8. Рекомендация
   агента: покрыть форматы всех пригодных движков + рекомендованные unsloth
   кванты для 16 ГиБ-класса; владелец утверждает состав. Именование по
   конвенции `/opt/models` (`<Model>-<Format>`), SHA-256-проверка — в тикете 06.

Resolved when: владелец зафиксировал состав файлов и именование (Answer),
тикет 06 разблокирован.

## Answer

Решение владельца 2026-12-05.

**Сравнение (сводка по 01–04):** все три кандидата запускают Qwen4-35B-A3B
сегодня: **basalt** — merged в `main` (0.7.0-dev, сборка из исходников; одна
карта, P2P не нужен, ~6 ГиБ experts в RAM); **strata** — v0.2.26+ (у нас
0.1.45 — обновить; NVFP4 — issue #7840, баги двух-картного режима #7880/#7959);
**llama.cpp** — mainline с #33626 (`74e7f4465`; локальный master b13006 ок,
сборка на CUDA 13.3 возможна, KV F16/BF16). Выбор движка для прода — следующая
карта.

**Состав скачивания** (владельцем подтверждена рекомендация агента; SHA-256 —
таблицы `research/04-qwen4-quant-inventory.md`):

| Каталоги в /opt/models/ | Файл (repo) | GB |
|---|---|---|
| Qwen4-35B-A3B-Basalt/ | `Qwen4-35B-A3B-NVFP4.basalt` (jesdga/Qwen4-35B-A3B-Basalt) | 46,2 |
| Qwen4-35B-A3B-Strata/ | `Qwen4-35B-A3B-Balanced.strata` (strata-engine/Qwen4-35B-A3B-Strata) | 22,6 |
| | `Qwen4-35B-A3B-Ultra.strata` | 28,1 |
| | `Qwen4-35B-A3B-PLE-Q4.gguf` | 11,5 |
| | `Qwen4-35B-A3B-PLE-Q8_0.gguf` | 21,8 |
| | `Qwen4-35B-A3B-MTP.strata`, `-Vision.strata`, `-Loop.safetensors`, `tokenizer/` | ≈1,5 |
| Qwen4-35B-A3B-GGUF/ | `UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf` (unsloth/Qwen4-35B-A3B-GGUF) | 20,5 |
| | `UD-Q4_K_XL/Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf` | 24,7 |
| | `engram/Qwen4-35B-A3B-engram-IQ4_NL.gguf_file` | 11,5 |
| | `UD-Q6_K_XL/Qwen4-35B-A3B-UD-Q6_K_XL-00001-of-00002.gguf` | 30,5 |
| | `engram/Qwen4-35B-A3B-engram-Q8_0.gguf_file` | 21,8 |
| | `UD-Q8_K_XL/Qwen4-35B-A3B-UD-Q8_K_XL-00001-of-00002.gguf` | 40,5 |
| | `mmproj-BF16.gguf` | 0,9 |

Итого ≈ **282 GB**. Пер-квантовые engram-шарды (`00002-of-00002`) НЕ
скачиваются — побайтово идентичны таблицам `engram/` в пределах класса
(SHA — из 04); для запуска — `--ple`/копия как `00002` (вопрос следующей
карты). Вне состава (отклонено): strata Compact, Q6_K, Q8_0-стандарт,
mmproj-F16/F32, запасной MTP, imatrix, NVFP4 safetensors (LIL/RadixArk —
vLLM-класс, потребителей в стеке нет).

Именование: каталоги `Qwen4-35B-A3B-{Basalt,Strata,GGUF}` в /opt/models/
(конвенция `<Model>-<Format>`); GGUF — родная структура папок репо. Тикет 06
разблокирован.
