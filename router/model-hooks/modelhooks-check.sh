#!/usr/bin/env bash
# Ежедневная проверка трансформ-шва model-hooks (ADR-0010; критерий тикета
# «Вердикт: причины и план исправления» карты qwen38-toolcalls, окно 14 суток).
#
# За окно CHECK_WINDOW_HOURS (по умолчанию 24 часа):
#   A. шов: healthz status=ok и upstream — роутер; дельта lifetime-счётчиков
#      requests>0 и transform_errors=0; журнал за окно: transform>0,
#      upstream_error=0.
#   B. bifrost-путь (bifrost.logs на nas, provider='llama', model='qwen3.8-27b'):
#      forced400      — принуждающие tool_choice-ошибки NInfer («cannot
#                       guarantee», «requires at least one tool call») — должны быть 0;
#      markup         — строки с текстовой разметкой tool-call в ответе (F1);
#      f4_length      — строки с finish_reason=length (F4);
#      retain_struct  — структурные retain-вызовы (до шва — ни одного за всю
#                       историю CH).
#      markup/f4 сравниваются НЕ с нулём, а с базой «до шва» (BASE_DAYS суток
#      перед APPLY_UTC): хронический фон 0,2–0,5% строк (форензика 12-03) шов
#      не снимает — он снимает принуждение и перерасход thinking-бюджета.
#
# Выход: строка TSV в $MODELSHOOKS_LOG_DIR/modelhooks-check.tsv (вся история,
# причина — в колонке reason), базовые ставки — в modelhooks-check.base.tsv
# (пишется один раз), состояние счётчиков — modelhooks-check.state, журнал
# systemd. Маркер modelhooks-check.marker при FAIL/WARN, снимается при PASS
# (причина остаётся в TSV). Коды: 0 = PASS/WARN, 1 = FAIL/CHECK_ERROR.
#
# Ручной прогон: ./router/model-hooks/modelhooks-check.sh
# По расписанию: modelhooks-check.timer — юниты рядом со скриптом, установка
# описана в README шва («Ежедневная проверка»).
# Пуш-канал для таких проверок в инфраструктуре не заведён: журнал + TSV.
set -uo pipefail

EP="${SHUNT_ENDPOINT:-http://127.0.0.1:8080}"
LOG_DIR="${MODELSHOOKS_LOG_DIR:-$HOME/monitoring}"
WINDOW_HOURS="${CHECK_WINDOW_HOURS:-24}"
NAS_SSH="${NAS_SSH:-nas}"
CH_CONTAINER="${CH_CONTAINER:-clickhouse}"
SHUNT_CONTAINER="${SHUNT_CONTAINER:-model-hooks}"

# Момент подъёма шва на прод-входе и окно «до» — те же сутки, что в приёмке.
APPLY_UTC="2026-12-04 07:36:50"
BASE_FROM="2026-11-20 00:00:00"
BASE_DAYS=14

[[ "$WINDOW_HOURS" =~ ^[0-9]+$ ]] || { echo "CHECK_ERROR: CHECK_WINDOW_HOURS не число" >&2; exit 1; }

mkdir -p "$LOG_DIR"
TSV="$LOG_DIR/modelhooks-check.tsv"
BASE_TSV="$LOG_DIR/modelhooks-check.base.tsv"
STATE="$LOG_DIR/modelhooks-check.state"
MARKER="$LOG_DIR/modelhooks-check.marker"

verdict=PASS
problems=()
note() { problems+=("$1"); [[ "$verdict" == PASS ]] && verdict=WARN; return 0; }
fail() { problems+=("$1"); [[ "$verdict" != CHECK_ERROR ]] && verdict=FAIL; return 0; }
cerr() { problems+=("$1"); verdict=CHECK_ERROR; return 0; }

# ---------------------------------------------------------------- A. шов
req=-1 req_d=-1 tf=-1 tf_d=-1 tcrw=-1 tcrw_d=-1 effrw=-1 effrw_d=-1
tferr=-1 tferr_d=-1 uperr=-1 uperr_d=-1
log_tf=-1 log_uperr=-1
p_req= p_tf= p_tcrw= p_effrw= p_tferr= p_uperr=
rows=NA errors=NA forced=NA markup=NA f4=NA retain=NA
b_rows=NA b_errors=NA b_forced=NA b_markup=NA b_f4=NA b_retain=NA
r_markup=NA r_f4=NA r_rows=NA

prev() { [[ -f "$STATE" ]] && sed -n "s/^$1=//p" "$STATE" | head -1; }
num() { sed -n "s/.*\"$1\":\([0-9][0-9]*\).*/\1/p" <<<"$st"; }

hz=$(curl -fsS -m 10 "$EP/healthz" 2>/dev/null)
if [[ -z "$hz" ]]; then
  cerr "шов не отвечает на $EP/healthz"
else
  grep -q '"status":"ok"' <<<"$hz" || fail "healthz не ok: $hz"
  grep -q '"upstream":"http://llama-swap:' <<<"$hz" || fail "upstream шва не роутер: $hz"
fi

st=$(curl -fsS -m 10 "$EP/modelhooks/stats" 2>/dev/null)
if [[ -z "$st" ]]; then
  cerr "нет $EP/modelhooks/stats"
else
  req=$(num requests); tf=$(num transforms)
  tcrw=$(num tool_choice_rewrites); effrw=$(num effort_rewrites)
  tferr=$(num transform_errors); uperr=$(num upstream_errors)
  # Lifetime-счётчики: сравниваем с прошлым прогоном, иначе стартовые значения
  # (например две DNS-ошибки подъёма 12-04) повторялись бы каждый день.
  p_req=$(prev requests); p_tf=$(prev transforms)
  p_tcrw=$(prev tool_choice_rewrites); p_effrw=$(prev effort_rewrites)
  p_tferr=$(prev transform_errors); p_uperr=$(prev upstream_errors)
  (( req == 0 )) && fail "через шов не прошёл ни один запрос с момента подъёма (lifetime requests=0)"
  if [[ -n "$p_req" ]]; then
    req_d=$((req - p_req)); tf_d=$((tf - p_tf))
    tcrw_d=$((tcrw - p_tcrw)); effrw_d=$((effrw - p_effrw))
    tferr_d=$((tferr - p_tferr)); uperr_d=$((uperr - p_uperr))
    (( tferr_d > 0 )) && fail "transform_errors за окно: +$tferr_d"
    (( req_d == 0 )) && note "за окно через шов не прошло ни одного запроса (шов простаивал)"
    (( uperr_d > 0 )) && note "upstream_errors за окно: +$uperr_d"
  else
    note "первый прогон: дельты счётчиков ещё не считались"
  fi
fi

if jl=$(docker logs "$SHUNT_CONTAINER" --since "${WINDOW_HOURS}h" 2>&1); then
  log_tf=$(grep -c '"event":"transform"' <<<"$jl" || true)
  log_uperr=$(grep -c '"event":"upstream_error"' <<<"$jl" || true)
  (( log_tf == 0 )) && note "в журнале шва за окно ни одного решения (transform=0)"
  (( log_uperr > 0 )) && note "upstream_error в журнале шва за окно: $log_uperr"
else
  cerr "docker logs $SHUNT_CONTAINER недоступен"
fi

# ---------------------------------------------------------------- B. bifrost-путь
# Порядок колонок фиксирован и разбирается по номеру: 1 win, 2 rows, 3 errors,
# 4 forced400, 5 markup, 6 f4_length, 7 retain_struct.
sql=$(cat <<EOF
SELECT 'win' AS win, count() AS rows, countIf(status='error') AS errors,
  countIf(positionCaseInsensitive(raw_response,'cannot guarantee')>0
       OR positionCaseInsensitive(raw_response,'requires at least one tool call')>0) AS forced400,
  countIf(position(raw_response,'<tool_call')>0 OR position(raw_response,'<invoke name=')>0) AS markup,
  countIf(position(raw_response,'\"finish_reason\":\"length\"')>0) AS f4_length,
  countIf(match(raw_response, '\"name\"\\\\s*:\\\\s*\"retain\"')>0) AS retain_struct
FROM bifrost.logs
WHERE provider='llama' AND model='qwen3.8-27b'
  AND timestamp >= greatest(now('UTC') - INTERVAL $WINDOW_HOURS HOUR,
                            toDateTime('$APPLY_UTC','UTC'));
SELECT 'base' AS win, count() AS rows, countIf(status='error') AS errors,
  countIf(positionCaseInsensitive(raw_response,'cannot guarantee')>0
       OR positionCaseInsensitive(raw_response,'requires at least one tool call')>0) AS forced400,
  countIf(position(raw_response,'<tool_call')>0 OR position(raw_response,'<invoke name=')>0) AS markup,
  countIf(position(raw_response,'\"finish_reason\":\"length\"')>0) AS f4_length,
  countIf(match(raw_response, '\"name\"\\\\s*:\\\\s*\"retain\"')>0) AS retain_struct
FROM bifrost.logs
WHERE provider='llama' AND model='qwen3.8-27b'
  AND timestamp >= toDateTime('$BASE_FROM','UTC')
  AND timestamp < toDateTime('$APPLY_UTC','UTC');
EOF
)
b64=$(printf '%s' "$sql" | base64 -w0)
ch=$(timeout 180 ssh -o BatchMode=yes "$NAS_SSH" \
  "echo $b64 | base64 -d > /tmp/modelhooks-check.sql && docker exec -i $CH_CONTAINER clickhouse-client --format=TSV < /tmp/modelhooks-check.sql; rm -f /tmp/modelhooks-check.sql" 2>/dev/null)

col() { awk -F'\t' -v n="$2" '$1=="'"$1"'" {print $n; exit}' <<<"$ch"; }
row_ok() { awk -F'\t' -v k="$1" '$1==k && NF==7 {found=1} END {exit found?0:1}' <<<"$ch"; }

if ! row_ok win || ! row_ok base; then
  cerr "ClickHouse-окно не получено (ssh $NAS_SSH, контейнер $CH_CONTAINER): ${ch:0:160}"
  rows=NA errors=NA forced=NA markup=NA f4=NA retain=NA
  b_rows=NA b_errors=NA b_forced=NA b_markup=NA b_f4=NA b_retain=NA
else
  rows=$(col win 2); errors=$(col win 3); forced=$(col win 4)
  markup=$(col win 5); f4=$(col win 6); retain=$(col win 7)
  b_rows=$(col base 2); b_errors=$(col base 3); b_forced=$(col base 4)
  b_markup=$(col base 5); b_f4=$(col base 6); b_retain=$(col base 7)

  rate() { awk -v v="$1" -v d="$BASE_DAYS" 'BEGIN {printf "%.3f", v/d}'; }
  r_markup=$(rate "$b_markup"); r_f4=$(rate "$b_f4"); r_rows=$(rate "$b_rows")
  r_forced=$(rate "$b_forced")
  # Порог — вдвое выше суточной базы, но не ниже 5 строк (шум малых дней).
  lim_markup=$(awk -v v="$r_markup" 'BEGIN {x=2*v; printf "%.1f", (x<5)?5:x}')
  lim_f4=$(awk -v v="$r_f4" 'BEGIN {x=2*v; printf "%.1f", (x<5)?5:x}')

  (( forced > 0 )) && fail "принуждающих tool_choice 400 в CH за окно: $forced (база «до шва» — $b_forced, или $r_forced/сутки)"
  (( rows == 0 )) && note "в CH за окно нет строк provider='llama', model='qwen3.8-27b'"
  awk -v a="$markup" -v b="$lim_markup" 'BEGIN {exit (a>b)?0:1}' && note "текстовая tool-call разметка в ответах: $markup за окно, база $r_markup/сутки (порог $lim_markup)"
  awk -v a="$f4" -v b="$lim_f4" 'BEGIN {exit (a>b)?0:1}' && note "finish_reason=length (F4): $f4 за окно, база $r_f4/сутки (порог $lim_f4)"
  (( retain == 0 )) && note "структурных retain-вызовов в CH за окно не видно (в базе «до шва» их $b_retain)"
fi

# ------------------------------------------------------------- запись результата
hdr=(date window_h ch_rows ch_errors forced400 markup f4_length retain_struct
     shunt_requests+ shunt_transforms+ tool_choice_rw+ effort_rw+ transform_errors+
     upstream_errors+ journal_transform journal_upstream_error verdict reason)
if [[ ! -f "$TSV" ]]; then ( IFS=$'\t'; printf '%s\n' "${hdr[*]}" ) > "$TSV"; fi
reason=""; ((${#problems[@]})) && reason=$(IFS='; '; echo "${problems[*]}")
row=($(date -u '+%Y-%m-%dT%H:%M:%SZ') "$WINDOW_HOURS" \
  "$rows" "$errors" "$forced" "$markup" "$f4" "$retain" \
  "$req_d" "$tf_d" "$tcrw_d" "$effrw_d" "$tferr_d" "$uperr_d" \
  "$log_tf" "$log_uperr" "$verdict" "$reason")
( IFS=$'\t'; printf '%s\n' "${row[*]}" ) >> "$TSV"

if [[ ! -f "$BASE_TSV" && "$b_rows" =~ ^[0-9]+$ ]]; then
  {
    printf '%s\t%s\t%s\n' 'окно_до' "$BASE_FROM -> $APPLY_UTC" "${b_rows} строк за $BASE_DAYS суток"
    printf '%s\t%s\n' 'forced400_всего' "$b_forced"
    printf '%s\t%s\n' 'markup_в_сутки' "$r_markup"
    printf '%s\t%s\n' 'f4_length_в_сутки' "$r_f4"
    printf '%s\t%s\n' 'retain_struct_всего' "$b_retain"
  } > "$BASE_TSV" 2>/dev/null || true
fi

if [[ "$req" != "-1" ]]; then
  {
    printf 'requests=%s\ntransforms=%s\n' "$req" "$tf"
    printf 'tool_choice_rewrites=%s\neffort_rewrites=%s\n' "$tcrw" "$effrw"
    printf 'transform_errors=%s\nupstream_errors=%s\n' "$tferr" "$uperr"
  } > "$STATE"
fi

if [[ "$verdict" == PASS ]]; then
  rm -f "$MARKER"   # статусный файл этого скрипта; причина — в колонке reason TSV
else
  printf '%s %s: %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$verdict" "$reason" > "$MARKER"
fi

echo "verdict=$verdict"
echo "шов: requests+$req_d transforms+$tf_d tool_choice+$tcrw_d effort+$effrw_d transform_errors+$tferr_d upstream_errors+$uperr_d (lifetime requests=$req transform_errors=$tferr upstream_errors=$uperr)"
echo "шов-журнал за окно: transform=$log_tf upstream_error=$log_uperr"
echo "CH llama/qwen3.8-27b за окно (не раньше $APPLY_UTC UTC): rows=$rows errors=$errors forced400=$forced markup=$markup f4_length=$f4 retain_struct=$retain"
echo "база «до шва» ($BASE_DAYS суток): rows=$b_rows ($r_rows/сутки) forced400=$b_forced ($r_forced/сутки) markup/сутки=$r_markup f4/сутки=$r_f4 retain_struct=$b_retain"
echo "история: $TSV"
((${#problems[@]})) && printf 'проблемы: %s\n' "${problems[*]}"
[[ "$verdict" == FAIL || "$verdict" == CHECK_ERROR ]] && exit 1
exit 0
