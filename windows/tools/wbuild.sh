#!/usr/bin/env bash
# ClearPath WINDOWS build (cross-compiled on Linux). Mirrors core/scripts/build.sh of the Linux project, with:
#   - the Windows engine copy  windows/engine/src 
#   - target_os=win, target_cpu=x64, Microsoft toolchain on the ciopfs mount windows/toolchain/vs (tools/toolchain-up.sh)
#   - Windows-only Brave layers compiled out (Brave VPN v1/v2: a paid Brave service, never in ClearPath)
#   - out folders: WinDev (DEV), WinLocalTest (LOCAL TEST), WinRelease (RELEASE)
#   tools/wbuild.sh <dev|localtest|release> <label> [gn target[,more]]
# Log: logs/build-<label>.log
set -u
W="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# Every Chromium build runs inside a CPU / memory budget (core/scripts/resource-scope.sh).
if [[ -z "${WEB3_IN_RESOURCE_SCOPE:-}" ]]; then
  exec "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/core/scripts/resource-scope.sh" wbuild "$0" "$@"
fi
F=${1:?flavor dev|localtest|release}; LABEL=${2:?label}; TARGET=${3:-}
# WIN_ENGINE selects the engine copy (default engine158, the pinned Chromium version in upstream/brave.json).
SRC="${WIN_ENGINE:-$W/engine158}/src"; CORE="$W/core-snapshot"; LINUX_CORE="$(cd "$W/../core" && pwd)"
# The pinned Brave version needs the Node range in its package.json devEngines (26.13.1 or newer); CP_NODE_BIN selects the Node
# install, else the 26.13.1 install (official tarball, SHA-256 checked) is used.
export PATH="${CP_NODE_BIN:-$HOME/.nvm/versions/node/v26.13.1/bin}:$SRC/third_party/depot_tools:$PATH"
# The Microsoft toolchain must be mounted (case-insensitive) before anything compiles.
[ -e "$W/toolchain/vs/win/Windows Kits/10/Include/10.0.28000.0/um/windows.h" ] || { echo "toolchain not mounted: tools/toolchain-up.sh" >&2; exit 3; }
GN=()
while read -r line; do [[ -z "$line" || "$line" == \#* ]] && continue; GN+=("--gn=${line%%=*}:${line#*=}"); done < "$CORE/config/gn-args.txt"
GN+=('--gn=enable_brave_vpn_v1:false' '--gn=enable_brave_vpn_v2:false' '--gn=enable_brave_page_graph:false')
# No debug symbols (avoids oversized outputs not needed for verification). Crash stacks are then unsymbolised.
GN+=('--gn=symbol_level:0' '--gn=blink_symbol_level:0' '--gn=v8_symbol_level:0')
python3 "$CORE/scripts/gen-netrule-table.py" --check --out "$SRC/brave/components/web3_netrule/address_table.inc" \
  --vectors "$CORE/tests/vectors/netrule-vectors.json" --excerpt "$CORE/data/netrule/NPC1_SECTION6.md" > /dev/null \
  || { echo "address table does not match the contract text: not building" >&2; exit 3; }
python3 "$CORE/branding/check-override-placeholders.py" "$SRC" > /dev/null || { echo "a string override lost a placeholder" >&2; exit 3; }
CONFIG=Static
case "$F" in
  dev) OUT=WinDev ;;
  localtest) OUT=WinLocalTest; GN+=('--gn=web3_build_flavor:"localtest"' '--gn=dcheck_always_on:false') ;;
  release) OUT=WinRelease; CONFIG=Release; NOKEY=1
    GN+=('--gn=web3_build_flavor:"release"' '--gn=brave_services_key:"clearpath-no-brave-services"'
         '--gn=service_key_aichat:"clearpath-placeholder"' '--gn=service_key_stt:"clearpath-placeholder"'
         '--gn=service_key_search:"clearpath-placeholder"' '--gn=enable_updater:false' '--gn=enable_crash_dialog:false'
         '--gn=brave_channel:""' '--gn=chrome_pgo_phase:0')
    [[ -z "${WEB3_RELEASE_RULES_KEY:-}" || "$WEB3_RELEASE_RULES_KEY" =~ ^[0-9a-f]{64}$ ]] || { echo "WEB3_RELEASE_RULES_KEY must be an Ed25519 PUBLIC key: 64 lower-case hex characters" >&2; exit 2; }   # it goes into a GN argument
   if [[ -n "${WEB3_RELEASE_RULES_KEY:-}" ]]; then GN+=("--gn=web3_release_rules_key:\"$WEB3_RELEASE_RULES_KEY\"")
    else GN+=('--gn=web3_release_candidate:true'); fi ;;
  *) echo "bad flavour $F" >&2; exit 2 ;;
esac
# WEB3_CLEARPATH_VERSION_NAME=<installer version> -> the browser shows it (GN arg clearpath_version_name).
if [[ -n "${WEB3_CLEARPATH_VERSION_NAME:-}" ]]; then
  printf '%s' "$WEB3_CLEARPATH_VERSION_NAME" | grep -Eq '^[0-9][A-Za-z0-9.+~-]*$' || { echo "bad WEB3_CLEARPATH_VERSION_NAME" >&2; exit 2; }
  GN+=("--gn=clearpath_version_name:\"$WEB3_CLEARPATH_VERSION_NAME\"")
fi
if [[ -z "${NOKEY:-}" ]]; then
  HP=$(python3 "$LINUX_CORE/scripts/harness-grant.py" pubkey) || { echo "no harness key" >&2; exit 3; }
  GN+=("--gn=web3_harness_public_key:\"$HP\"")
fi
[[ -n "$TARGET" ]] && GN+=("--target=$TARGET")
[[ -n "${WEB3_KEEP_GOING:-}" ]] && GN+=("--ninja=k:0")
# Compile jobs are limited so that timing-sensitive browser tests on the same machine keep their cores.
GN+=("--ninja=j:${WIN_JOBS:-12}")  # 12 = the CPU budget (core/scripts/resource-scope.sh)
mkdir -p "$W/logs"; LOG="$W/logs/build-$LABEL.log"
cd "$SRC/brave" || exit 2
# Windows version of this candidate (tools/win-version.sh): written only when it changes (no needless rebuild).
WV=$("$W/tools/win-version.sh") || exit 3
python3 build/util/version.py update "$SRC/chrome/VERSION" --brave-version "$WV" && python3 build/util/version.py gen "$SRC/chrome/VERSION" \
  || { echo "could not set the Windows version $WV" >&2; exit 3; }
START=$(date +%s)
echo "wbuild $F $LABEL commit=$(git rev-parse HEAD) out=out/$OUT start=$(date -u +%FT%TZ)" > "$LOG"
nice -n 5 pnpm run build "$CONFIG" -C "$SRC/out/$OUT" --target_os=win --target_arch=x64 "${GN[@]}" >> "$LOG" 2>&1
RC=$?
if grep -a -q "Build argument has no effect" "$LOG"; then echo "REFUSED: a build argument had no effect" | tee -a "$LOG"; grep -a -A3 "Build argument has no effect" "$LOG" | head; RC=5; fi
echo "exit=$RC seconds=$(( $(date +%s) - START ))" >> "$LOG"; tail -1 "$LOG"; exit $RC
