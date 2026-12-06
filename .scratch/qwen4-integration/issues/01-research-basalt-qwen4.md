# Research: поддержка Qwen4-35B-A3B в basalt

Status: resolved
Type: research
Blocked by:

## Question

(AFK, research-субагент) Как обстоит дело с Qwen4-35B-A3B в basalt
(jesdga95/basalt — движок для Blackwell, форк Strata): запускается ли он
сегодня и на какой версии/ветке, или поддержка в работе / отсутствует.

Конкретно:

1. **Статус поддержки**: репо уже содержит `data/profiles/qwen4exp-40x256.prof`
   и `qwen4exp-48x512.prof`, `data/draft-vocab/qwen4-mtp.txt` — это merged
   поддержка, эксперимент, community-ран? Проверить README/таблицу моделей
   (Qwen4 в ней нет), `docs/changelog/`, `docs/community.md`, issues/releases
   GitHub, сайт basalt.jgulfo.com.
2. **Артефакт**: какой формат нужен (`.basalt`-пак: NVFP4-ядро + GGUF-эксперты?
   — `docs/model-file.md`, `docs/precision/*`), откуда его брать: готовый
   HF-пак (org jesdga — есть ли Qwen4-репо) или конвертация из unsloth GGUF /
   NVFP4 (какой инструмент, команда, пример по `docs/architecture/adding-a-model.md`
   или примерам других моделей).
3. **Требования движка** к Qwen4: CUDA 13 (какой minor — у нас в образе
   13.3), glibc/GLIBCXX, multi-GPU (`gpu: "0,1"`, `gpu-mode: peer` — совместимо
   с нашим P2P-драйвером?), RAM для экспертов MoE (8+1 из 256 активных).
4. **Engram**: Qwen4 несёт 20B n-gram-вложение — как basalt с ним справляется:
   резидент в RAM/VRAM, offload на SSD (как Unsloth Desktop), или отдельный
   файл/флаг? Что это ест по памяти.
5. **Serve**: конфиг для запуска (`basalt serve --config`), OpenAI/Anthropic
   API, drafter MTP по умолчанию, Vision-поддержка у Qwen4 (есть ли у него
   vision-путь, как у Qwen3.8-27B).
6. Пересечься с тикетом 02 (strata — базовая ветка basalt): не дублировать,
   раздельно зафиксировать, что где проверено.

Resolved when: находки — `research/01-basalt-qwen4.md`, ответ — «запускается
сегодня на версии X (какой артефакт, какой конфиг) / в работе (что, когда,
на какой ветке) / не поддерживается (ближайший путь)».

## Answer

Запускается сегодня на **`main` (HEAD `a52b57980`, 2026-12-05), собранном из
исходников** (CUDA 13, GCC 13+); в релизах поддержки ещё нет — последний v0.6.2
(2026-12-02) Qwen4 не знает, HF-пак требует «Basalt 0.7.0 or later (`main` until
0.7.0 is out)». Поддержка merged (не эксперимент): полные model/precision-страницы
`qwen4exp` (общий shape с Flash-Next), profile `qwen4exp-40x256.prof`, draft-vocab
`qwen4-mtp.txt`, 6 community-ранов в репо (свежайший 2026-12-05), артефакт
`jesdga/Qwen4-35B-A3B-Basalt/Qwen4-35B-A3B-NVFP4.basalt` (43,0 GiB; experts NVFP4,
dense Q6_K, PLE Q8_0 с SSD-чтением, MTP+DFlash 2 drafter'ы, vision tower) — 325k
загрузок за сутки. Конфиг: одна карта (maxGpus 1, P2P не нужен — GPU1 свободен),
`kv int8`, `--max-context` до 1M, DFlash 2 по умолчанию на одной карте; на
16-GiB-карте ~6 GiB экспертов в page-locked RAM (17,5 GiB зафиксированных) —
на 59 GiB RAM укладываемся. Engram (PLE 20B) — внутри `.basalt`, строки читаются
с SSD, отдельного offload-флага и резидентной памяти нет. Serve: `basalt serve
<pack>` / `--config` (v2), OpenAI+Anthropic на 127.0.0.1:8080, vision
`--vision dynamic`, reasoning effort xhigh|high|low|off. В README/FAQ Qwen4 ещё
не внесён (таблица моделей 9 шт.) — формально «не в каталоге», но модель в
движке и реестре. Findings: `research/01-basalt-qwen4.md`.
