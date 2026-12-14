#!/usr/bin/env bash
# Сэмплер ресурсов на время прогона: VRAM обеих карт, MemAvailable, swap, si/so.
#
#   ./monitor.sh <out.tsv> [interval_s]
#
# Останов: kill -TERM <pid> (или Ctrl-C). Файл — TSV с заголовком:
#   ts  gpu0_free_mib  gpu0_used_mib  gpu1_free_mib  gpu1_used_mib  mem_avail_mib  swap_used_mib  si  so
#
# Минимум свободной VRAM GPU1 (красная линия ≥ 512 MiB):
#   awk -F'\t' 'NR>1 && $4<min{min=$4} END{print min}' out.tsv
# Пиковый swap в GiB:
#   awk -F'\t' 'NR>1 && $7>max{max=$7} END{printf "%.2f\n", max/1024}' out.tsv
set -euo pipefail
OUT="${1:?usage: monitor.sh <out.tsv> [interval_s]}"
INTERVAL="${2:-2}"

printf 'ts\tgpu0_free_mib\tgpu0_used_mib\tgpu1_free_mib\tgpu1_used_mib\tmem_avail_mib\tswap_used_mib\tsi\tso\n' >"$OUT"

read_mem() {
    awk '/^MemAvailable:/{printf "%d", $2/1024} /^SwapTotal:|^SwapFree:/{v[$1]=$2} END{printf "\t%d", (v["SwapTotal:"]-v["SwapFree:"])/1024}' /proc/meminfo
}
read_vm() { awk '/^pswpin/{si=$2} /^pswpout/{so=$2} END{print si"\t"so}' /proc/vmstat; }

prev="$(read_vm)"
while true; do
    ts=$(date +%s)
    gpu=$(nvidia-smi --query-gpu=index,memory.free,memory.used --format=csv,noheader,nounits 2>/dev/null | sort -n)
    g0f=$(echo "$gpu" | awk -F', ' 'NR==1{print $2}')
    g0u=$(echo "$gpu" | awk -F', ' 'NR==1{print $3}')
    g1f=$(echo "$gpu" | awk -F', ' 'NR==2{print $2}')
    g1u=$(echo "$gpu" | awk -F', ' 'NR==2{print $3}')
    mem="$(read_mem)"
    cur="$(read_vm)"
    dsi=$(( $(echo "$cur" | cut -f1) - $(echo "$prev" | cut -f1) ))
    dso=$(( $(echo "$cur" | cut -f2) - $(echo "$prev" | cut -f2) ))
    prev="$cur"
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%d\t%d\n' \
        "$ts" "$g0f" "$g0u" "$g1f" "$g1u" "$mem" "$dsi" "$dso" >>"$OUT"
    sleep "$INTERVAL"
done
