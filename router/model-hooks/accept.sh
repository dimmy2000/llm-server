#!/usr/bin/env bash
# accept.sh — приёмка шва model-hooks: 5 LLM-запросов через шов + журнал/статистика.
#
# Использование:
#   ./accept.sh [ENDPOINT] [DIR_REPRO] [CONTAINER]
#     ENDPOINT  — вход шва, по умолчанию http://127.0.0.1:8080
#                 (проверка тени перед включением: http://127.0.0.1:18080)
#     DIR_REPRO — каталог с записанными repro-телами (по умолчанию —
#               .scratch/toolcall-fixes/assets/live-repro/ репозитория)
#     CONTAINER — имя контейнера шва для строк журнала решений (по умолчанию model-hooks)
#
# Каждый кейс сравнивает ответ шва с тем, что делал движок без шва
# (записано в DIR_REPRO и в ADR-0010). Выход: 0 — все PASS; 1 — есть FAIL;
# 2 — шва на ENDPOINT нет (404 на /modelhooks/stats).
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENDPOINT="${1:-http://127.0.0.1:8080}"
REPRO="${2:-$SCRIPT_DIR/../../.scratch/toolcall-fixes/assets/live-repro}"
CONTAINER="${3:-model-hooks}"   # имя контейнера шва — откуда читать журнал решений
MODEL="qwen3.8-27b"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
fails=0

row() { # name, expected, actual, ok(0/1)
  printf '%-22s %-34s %-34s %s\n' "$1" "$2" "$3" "$([ "$4" = 0 ] && echo PASS || echo '<< FAIL')"
  [ "$4" = 0 ] || fails=$((fails+1))
}
jqf() { jq -r "$1 // \"—\"" 2>/dev/null < "$TMP/body" | head -1; }
post_file() { # file
  code=$(curl -sS -m 120 -o "$TMP/body" -w '%{http_code}' -X POST "$ENDPOINT/v1/chat/completions" \
    -H 'Content-Type: application/json' -d @"$1" 2>"$TMP/err") || code="curl"
}
post_json() { # inline json
  code=$(curl -sS -m 120 -o "$TMP/body" -w '%{http_code}' -X POST "$ENDPOINT/v1/chat/completions" \
    -H 'Content-Type: application/json' -d "$1" 2>"$TMP/err") || code="curl"
}
err_snip() { jq -r '.error.message // .message // ""' 2>/dev/null < "$TMP/body" | cut -c1-46; }

echo "ENDPOINT=$ENDPOINT"
echo "REPRO=$REPRO"
[ -f "$REPRO/req_E4.json" ] || { echo "нет repro-тел в REPRO"; exit 2; }
printf '%-22s %-34s %-34s %s\n' CHECK EXPECTED ACTUAL VERDICT

# 0. Есть ли шов на этом входе
curl -sS -m 10 -o "$TMP/stats0" -w '' "$ENDPOINT/modelhooks/stats" >/dev/null 2>&1
if ! jq -e '.requests' "$TMP/stats0" >/dev/null 2>&1; then
  echo "на $ENDPOINT шва model-hooks нет (/modelhooks/stats не отвечает) — это живой роутер без шва"
  echo "статус приёмки: шв не применён"; exit 2
fi

# 1. F3: принуждение именованной функции bash (записанный 400-запрос)
post_file "$REPRO/req_E4.json"
fin=$(jqf '.choices[0].finish_reason')
[ "$code" = 200 ] && [ "$fin" != "—" ] && ok=0 || ok=1
row "f3_named_function" "200, finish_reason есть" "$code, finish=$fin $(err_snip)" $ok

# 2. F3: required + реальный инструмент -> структурный tool_call
post_json '{"model":"'$MODEL'","messages":[{"role":"user","content":"Сложи 2 и 2."}],"tools":[{"type":"function","function":{"name":"calculator","description":"Складывает два числа","parameters":{"type":"object","properties":{"a":{"type":"number"},"b":{"type":"number"}},"required":["a","b"]}}}],"tool_choice":"required","max_completion_tokens":256}'
call=$(jqf '.choices[0].message.tool_calls[0].function.name')
fin=$(jqf '.choices[0].finish_reason')
[ "$code" = 200 ] && [ "$call" = "calculator" ] && ok=0 || ok=1
row "f3_required" "200, tool_call=calculator" "$code, finish=$fin, call=$call $(err_snip)" $ok

# 3. F4: бюджет 128 с xhigh (записанный пустой ответ) -> thinking выключен
post_file "$REPRO/req_E5.json"
rt=$(jqf '.usage.completion_tokens_details.reasoning_tokens')
cl=$(jq -r '(.choices[0].message.content // "") | length' < "$TMP/body" 2>/dev/null || echo 0)
[ "$code" = 200 ] && [ "${cl:-0}" -gt 0 ] && [ "${rt:-0}" -lt 128 ] && ok=0 || ok=1
row "f4_budget_128" "200, content>0, reasoning<128" "$code, content_len=$cl, reasoning=$rt" $ok

# 4. F4: бюджет 2048 с xhigh (записанный: reasoning=2048, content пуст) -> понижён
post_json '{"model":"'$MODEL'","messages":[{"role":"user","content":"Рассуждай максимально подробно о том, почему небо голубое и что было бы, если бы оно не было голубым."}],"reasoning_effort":"xhigh","max_completion_tokens":2048}'
rt=$(jqf '.usage.completion_tokens_details.reasoning_tokens')
cl=$(jq -r '(.choices[0].message.content // "") | length' < "$TMP/body" 2>/dev/null || echo 0)
[ "$code" = 200 ] && [ "${cl:-0}" -gt 0 ] && [ "${rt:-0}" -lt 2048 ] && ok=0 || ok=1
row "f4_budget_2048" "200, content>0, reasoning<2048" "$code, content_len=$cl, reasoning=$rt" $ok

# 5. Стрим и прозрачность: SSE проходит, /v1/models не трогается
code=$(curl -sS -m 60 -o "$TMP/sse" -w '%{http_code}' -N -X POST "$ENDPOINT/v1/chat/completions" \
  -H 'Content-Type: application/json' \
  -d '{"model":"'$MODEL'","messages":[{"role":"user","content":"Одно предложение про небо."}],"stream":true,"max_completion_tokens":64}' 2>/dev/null)
grep -q '^data:' "$TMP/sse" && sse=y || sse=n
[ "$code" = 200 ] && [ "$sse" = y ] && ok=0 || ok=1
row "stream_sse" "200, SSE-фреймы" "$code, data:фрагментов=$(grep -c '^data:' "$TMP/sse")" $ok

code=$(curl -sS -m 10 -o "$TMP/models" -w '%{http_code}' "$ENDPOINT/v1/models")
ok=$([ "$code" = 200 ] && echo 0 || echo 1)
row "models_passthrough" "200" "$code, $(jq -r '.data | length' < "$TMP/models" 2>/dev/null || echo '?') моделей" $ok

# 6. Журнал решений
curl -sS -m 10 -o "$TMP/stats" "$ENDPOINT/modelhooks/stats"
tc=$(jq -r '.tool_choice_rewrites // 0' < "$TMP/stats")
ef=$(jq -r '.effort_rewrites // 0' < "$TMP/stats")
[ "$tc" -ge 1 ] && [ "$ef" -ge 2 ] && ok=0 || ok=1
row "hook_counters" "tool_choice≥1, effort≥2" "tool_choice=$tc, effort=$ef" $ok
echo "решения шва (docker logs $CONTAINER | grep transform):"
docker logs "$CONTAINER" 2>&1 | grep '"event":"transform"' | tail -6 || echo "  (контейнер $CONTAINER не в docker или журнал пуст)"

echo
if [ "$fails" = 0 ]; then echo "ИТОГ: все проверки PASS"; exit 0; fi
echo "ИТОГ: FAIL-кейсов: $fails"; exit 1
