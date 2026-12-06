# Task: собрать тестовый образ с тремя движками Qwen4 и standalone-харнесс

Status: open
Type: task
Blocked by: 01, 02, 03

## Question

(AFK) По итогам research 01–03 собрать **тестовый образ** с basalt, Strata
0.2.x и llama.cpp, поддерживающий запуск Qwen4-35B-A3B standalone, и
подготовить харнесс для прогонов без llama-swap.

Требования:

- Отдельный тестовый тег (например `llm-server/router:qwen4-test-<date>`),
  не меняющий текущий прод-образ; прод-контейнеры на время сборки не
  пересоздавать.
- В образе — все три движка и их runtime-зависимости; версии/хэши/коммиты
  из research 01–03, точные пины — в Dockerfile и Answer.
- Standalone-скрипты запуска/останова для каждого движка в
  `.scratch/qwen4-deployment/harness/` (или `router/qwen4/`, если решено
  переносить в репозиторий): basalt, strata (Balanced/Ultra/GGUF), llama.cpp
  (Q4/Q6), с путями к `/opt/models` и свободными портами.
- Проверка: каждый движок стартует и отвечает на health/`/v1/models`;
  холодный старт и первичные ошибки записаны. Тесты на GPU — только после
  остановки прод-стека (разрешение владельца).
- Никаких правок прод-`config.d/`, `config.yaml`, compose и `hooks.json` —
  это тикет 12.

Resolved when: образ собран, харнесс лежит в репозитории/`.scratch`, каждый
движок запускается standalone, Answer содержит тег образа, пины, команды и
известные проблемы.

## Answer
