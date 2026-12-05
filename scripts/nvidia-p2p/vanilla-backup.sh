#!/usr/bin/env bash
# Build the vanilla (unpatched) NVIDIA 615.71.09 open kernel modules for a
# target kernel and store them as the fast-rollback backup:
#   /opt/nvidia-615.71.09/backup-vanilla-modules-<kernel>/
#
# The host runs the patched "p2p" modules (rebuild-modules.sh,
# docs/NVIDIA_P2P.md). The vanilla rollback path swaps the installed
# patched modules for these unpatched ones (driver stays up, P2P goes
# away, no apt/network needed) — which only works if a backup exists for
# the running kernel. This script creates that backup.
#
# It does NOT touch the running system: no modules_install, no depmod,
# no reboot; the build happens in the dormant vanilla source tree.
#
# Usage:
#   sudo vanilla-backup.sh                     # for the running kernel
#   sudo vanilla-backup.sh -k 7.0.0-45-generic # for another kernel
#
# Re-running for the same kernel refreshes the backup. Requires the
# target kernel's headers (/lib/modules/<kver>/build).
set -euo pipefail

SRC=${VANILLA_SRC:-/opt/nvidia-615.71.09/open-gpu-kernel-modules-615.71.09}
BACKUP_ROOT=${BACKUP_ROOT:-/opt/nvidia-615.71.09}
KVER=$(uname -r)
JOBS=$(nproc)
MODULES=(nvidia nvidia-modeset nvidia-drm nvidia-uvm nvidia-peermem)

die() { echo "error: $*" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    -k|--kernel)     KVER=$2; shift 2 ;;
    --src)           SRC=$2; shift 2 ;;
    --backup-root)   BACKUP_ROOT=$2; shift 2 ;;
    -j|--jobs)       JOBS=$2; shift 2 ;;
    -h|--help)       grep '^#' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *)               die "unknown argument: $1" ;;
  esac
done

[[ -d "$SRC/kernel-open" ]] || die "vanilla source tree not found: $SRC"
[[ -d "/lib/modules/$KVER/build" ]] \
  || die "no headers for $KVER (install linux-headers-$KVER)"

# Newer kernels (7.0.0-44+) no longer define `struct cxl_dev_state` (or lack
# <cxl/cxl.h> altogether); the build then dies with "field 'cxlds' has
# incomplete type". Drop cxl/cxl.h from the required-header list so the CXL
# code path compiles out — the same fix as
# .scratch/capy-p2p-bench/assets/cxl44-header-presence.patch.
MK="$SRC/kernel-open/header-presence-tests.mk"
HDRS="/usr/src/linux-headers-$KVER"
if [[ -f "$MK" ]] \
   && ! { [[ -f "$HDRS/include/cxl/cxl.h" ]] \
          && grep -q 'struct cxl_dev_state' "$HDRS/include/cxl/cxl.h"; }; then
  grep -q 'cxl/cxl.h' "$MK" \
    && sed -i '/[[:space:]]cxl\/cxl.h[[:space:]]*\\$/d' "$MK"
  # The generated conftest/headers.h keeps the stale NV_CXL_CXL_H_PRESENT
  # define (a shrunk dependency list does not force regeneration), so drop
  # the cached artifacts to force a clean re-derivation.
  rm -f "$SRC/kernel-open/conftest/headers.h" \
        "$SRC/kernel-open/conftest/header_presence/cxl/cxl.h.part"
  echo "note: kernel $KVER lacks usable cxl/cxl.h — dropped it from the required-header list"
fi

echo "source:      $SRC (unpatched tarball, tag 615.71.09)"
echo "target kernel: $KVER"
echo "jobs: $JOBS"

echo "== build vanilla modules =="
make -C "$SRC" modules -j"$JOBS" KERNEL_UNAME="$KVER"

BAK="$BACKUP_ROOT/backup-vanilla-modules-$KVER"
mkdir -p "$BAK"

echo "== collect built modules =="
BAK_FILES=()
for m in "${MODULES[@]}"; do
  # Built .ko lands in the source tree; pick the one whose vermagic
  # matches the target kernel (guards against a stale build).
  ko=""
  while read -r f; do
    vm=$(modinfo -F vermagic "$f" 2>/dev/null || true)
    [[ "$vm" == *"$KVER"* ]] && { ko="$f"; break; }
  done < <(find "$SRC" -name "$m.ko" 2>/dev/null)
  [[ -n "$ko" ]] || die "no built $m.ko with vermagic $KVER (headers stale? run make clean?)"
  cp -f "$ko" "$BAK/$m.ko"
  BAK_FILES+=("$m.ko")
  printf '  %s  %s\n' "$(modinfo -F vermagic "$BAK/$m.ko")" "$BAK/$m.ko"
done

( cd "$BAK" && sha256sum "${BAK_FILES[@]}" > sha256sums )
cat > "$BAK/BUILD.json" <<EOF
{
  "kernel": "$KVER",
  "driver": "615.71.09 (vanilla, unpatched)",
  "source": "$SRC",
  "built": "$(date -Is)",
  "note": "fast-rollback backup for docs/NVIDIA_P2P.md 'Откат на vanilla-модули'"
}
EOF

echo
echo "backup ready: $BAK"
echo "  $(ls "$BAK" | tr '\n' ' ')"
echo
echo "installed modules untouched. Use this backup per docs/NVIDIA_P2P.md."
