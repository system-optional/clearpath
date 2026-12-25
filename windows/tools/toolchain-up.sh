#!/usr/bin/env bash
# Mounts the Microsoft toolchain case-insensitively (Chromium's own Linux->Windows method: ciopfs, a FUSE filesystem).
# Needed after every reboot. Backing store: toolchain/vs.ciopfs ; mount point: toolchain/vs
# Rebuild from scratch (if the backing store is lost): with toolchain-setup.sh.
W="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
mountpoint -q "$W/toolchain/vs" && { echo "already mounted"; exit 0; }
# The engine copy is engine158 (WIN_ENGINE selects the copy, as in wbuild.sh)
CIOPFS="${WIN_ENGINE:-$W/engine158}/src/build/ciopfs"
[ -x "$CIOPFS" ] || { echo "ciopfs not found: $CIOPFS" >&2; exit 1; }
"$CIOPFS" "$W/toolchain/vs.ciopfs" "$W/toolchain/vs" && echo mounted
