#!/usr/bin/env bash
# Ticket 06 (map qwen4-integration): download Qwen4-35B-A3B artifacts into
# /opt/models/ per the decision in issues/05-download-plan.md.
# No docker operations, no engine starts (hard constraint of the map).
# Each file: curl with resume -> size + SHA-256 check -> atomic rename.
# Re-runnable: already-verified files are skipped.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
DEST="/opt/models"
MANIFEST="$HERE/manifest.txt"
LOG="$HERE/../downloads.log"
PAR="${1:-3}"

export DEST
dl_one() {
  local line="$1" url rel size sha out part actual_size actual_sha attempt
  IFS='|' read -r url rel size sha <<< "$line"
  out="$DEST/$rel"; part="$out.part"
  mkdir -p "$(dirname "$out")"
  if [ -f "$out" ] && [ "$(stat -c%s "$out")" = "$size" ] \
     && [ "$(sha256sum "$out" | awk '{print $1}')" = "$sha" ]; then
    echo "OK   $rel (already present, verified)"
    return 0
  fi
  [ -f "$part" ] || : > "$part"
  if [ "$(stat -c%s "$part" 2>/dev/null || echo 0)" != "$size" ]; then
    for attempt in 1 2 3 4 5 6 7 8; do
      if curl -sSL --fail --show-error --retry 5 --retry-delay 10 \
           --retry-all-errors -C - -o "$part" "$url"; then
        break
      fi
      echo "WARN $rel: curl attempt $attempt failed, retrying in 15s"
      sleep 15
    done
  fi
  actual_size="$(stat -c%s "$part" 2>/dev/null || echo -1)"
  actual_sha="$(sha256sum "$part" 2>/dev/null | awk '{print $1}')"
  if [ "$actual_size" = "$size" ] && [ "$actual_sha" = "$sha" ]; then
    mv -f "$part" "$out"
    echo "OK   $rel (${size} bytes)"
  else
    echo "FAIL $rel: size ${actual_size} expected $size; sha ${actual_sha} expected $sha"
    return 1
  fi
}
export -f dl_one

: > "$LOG"
echo "START $(date -Is) parallel=$PAR dest=$DEST" >> "$LOG"
grep -v '^#' "$MANIFEST" | grep -v '^[[:space:]]*$' \
  | xargs -P "$PAR" -I{} bash -c 'dl_one "$@"' _ {} >> "$LOG" 2>&1
ok="$(grep -c '^OK   ' "$LOG" || true)"
fail="$(grep -c '^FAIL ' "$LOG" || true)"
echo "DONE ok=$ok fail=$fail at $(date -Is)" >> "$LOG"
