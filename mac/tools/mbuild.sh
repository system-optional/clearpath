#!/usr/bin/env bash
# ClearPath macOS build — RUNS ON A MAC (Apple Silicon) with Apple's developer tools installed and their licence accepted
# by the Mac's owner: either the standalone Command Line Tools (no Apple Account needed) or full Xcode.
# Mirrors windows/tools/wbuild.sh and the Linux
# core/scripts/build.sh:
#   - engine copy: ~/ClearPath-build.noindex/engine/src (the pinned Brave/Chromium version in upstream/brave.json)
#   - target_os=mac, target_cpu=arm64 (Apple Silicon); Intel (x64) is a separate later build
#   - ClearPath's GN switches (core/config/gn-args.txt) + Mac-only Brave layers off (Brave VPN, Sparkle, updater)
#   - with full Xcode: Assets.car (icon catalog) from the build's AppIcon.appiconset with Apple's actool, and ANGLE's
#     Metal shaders compiled at build time; with Command Line Tools only (no actool, no Metal compiler): the icon is
#     the build's app.icns (tools/mpackage.sh drops the catalog) and ANGLE compiles its shaders at run time
#   - out folders: MacDev (DEV), MacLocalTest (LOCAL TEST), MacRelease (RELEASE)
#   tools/mbuild.sh <dev|localtest|release> <label> [gn target]
# DEV / LOCAL TEST need the test-harness PUBLIC key (made on the Linux build machine: python3 core/scripts/harness-grant.py pubkey):
#   CLEARPATH_HARNESS_PUBKEY=<hex> tools/mbuild.sh dev first
set -u
M="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
F=${1:?flavor dev|localtest|release}; LABEL=${2:?label}; TARGET=${3:-}
. "$M/tools/menv.sh"   # SRC, PATH, and every cache inside the build folder
CORE="$M/core-snapshot"
# 4 compile jobs (one per performance core); tools/mguard.sh stops the build on memory exhaustion.
MAC_JOBS=${MAC_JOBS:-4}
[ "$(uname -s)" = Darwin ] || { echo "mbuild.sh runs on a Mac (the macOS SDK may only be used on Apple hardware)" >&2; exit 3; }
xcrun --sdk macosx --show-sdk-path >/dev/null || { echo "Xcode / macOS SDK not found (xcode-select -p)" >&2; exit 3; }
[ -d "$SRC/brave" ] || { echo "no engine at $SRC (see the build instructions)" >&2; exit 3; }
# Identity consistency first (the same check as on Linux).
python3 "$M/tools/check-mac-identity.py" "$SRC/brave" > /dev/null || { echo "Mac identity check FAILED" >&2; exit 3; }

# Assets.car for this build's icon (Apple's actool, part of full Xcode only).
ICONS="$SRC/brave/app/theme/brave/mac/clearpath-$F"
if xcrun -f actool >/dev/null 2>&1; then
  TMP=$(mktemp -d); mkdir -p "$TMP/Assets.xcassets"
  echo '{"info":{"version":1,"author":"clearpath"}}' > "$TMP/Assets.xcassets/Contents.json"
  cp -R "$ICONS/AppIcon.appiconset" "$TMP/Assets.xcassets/"
  xcrun actool --compile "$TMP" --platform macosx --minimum-deployment-target 13.0 --app-icon AppIcon \
    --output-partial-info-plist "$TMP/partial.plist" "$TMP/Assets.xcassets" > "$TMP/actool.log" 2>&1 \
    || { cat "$TMP/actool.log" >&2; echo "actool failed" >&2; exit 3; }
  cp "$TMP/Assets.car" "$ICONS/Assets.car"; rm -rf "$TMP"
else
  echo "no actool (Command Line Tools): icon = clearpath-$F/app.icns; mpackage.sh removes the bundled icon catalog"
fi

GN=()
while read -r line; do [[ -z "$line" || "$line" == \#* ]] && continue; GN+=("--gn=${line%%=*}:${line#*=}"); done < "$CORE/config/gn-args.txt"
GN+=('--gn=enable_brave_vpn_v1:false' '--gn=enable_brave_vpn_v2:false' '--gn=enable_brave_page_graph:false' '--gn=enable_sparkle:false' '--gn=enable_updater:false'
     '--gn=skip_signing:true' '--gn=symbol_level:0' '--gn=blink_symbol_level:0' '--gn=v8_symbol_level:0'
     "--ninja=local_jobs:$MAC_JOBS"    # siso's local limit (Brave's j:N only reaches SISO_LIMITS with remote execution)
     '--ninja=k:0')   # keep going past a failed step: every compile error of a run shows at once;
                      # the build still fails and nothing is linked from a failed object
# ANGLE's internal Metal shaders: prebuilt only when a working Metal compiler exists (full Xcode + its Metal component);
# otherwise macOS's Metal framework compiles them when the browser starts (ANGLE's own iOS path).
xcrun metal --version >/dev/null 2>&1 || GN+=('--gn=angle_metal_prebuild_internal_shaders:false')
python3 "$CORE/scripts/gen-netrule-table.py" --check --out "$SRC/brave/components/web3_netrule/address_table.inc" \
  --vectors "$CORE/tests/vectors/netrule-vectors.json" --excerpt "$CORE/data/netrule/NPC1_SECTION6.md" > /dev/null \
  || { echo "address table does not match the contract text: not building" >&2; exit 3; }
python3 "$CORE/branding/check-override-placeholders.py" "$SRC" > /dev/null || { echo "a string override lost a placeholder" >&2; exit 3; }
CONFIG=Static
case "$F" in
  dev) OUT=MacDev ;;
  localtest) OUT=MacLocalTest; GN+=('--gn=web3_build_flavor:"localtest"' '--gn=dcheck_always_on:false') ;;
  release) OUT=MacRelease; CONFIG=Release; NOKEY=1
    GN+=('--gn=web3_build_flavor:"release"' '--gn=brave_services_key:"clearpath-no-brave-services"'
         '--gn=service_key_aichat:"clearpath-placeholder"' '--gn=service_key_stt:"clearpath-placeholder"'
         '--gn=service_key_search:"clearpath-placeholder"' '--gn=enable_crash_dialog:false'
         '--gn=brave_channel:""' '--gn=chrome_pgo_phase:0'
         # No ThinLTO: its final link runs 8 code-generation threads over the whole browser (far more memory than a Mac with 8 GB has);
         # on macOS no security feature depends on it (CFI is Linux x64 / ChromeOS only, sanitizers.gni). Costs a few
         # per cent speed and some size; the link is then like DEV's.
         '--gn=use_thin_lto:false')
    # else an internal candidate
    [[ -z "${WEB3_RELEASE_RULES_KEY:-}" || "$WEB3_RELEASE_RULES_KEY" =~ ^[0-9a-f]{64}$ ]] || { echo "WEB3_RELEASE_RULES_KEY must be an Ed25519 PUBLIC key: 64 lower-case hex characters" >&2; exit 2; }   # it goes into a GN argument
    if [[ -n "${WEB3_RELEASE_RULES_KEY:-}" ]]; then GN+=("--gn=web3_release_rules_key:\"$WEB3_RELEASE_RULES_KEY\"")
    else GN+=('--gn=web3_release_candidate:true'); fi ;;
  *) echo "bad flavour $F" >&2; exit 2 ;;
esac
# WEB3_CLEARPATH_VERSION_NAME=<package version> -> the browser shows it (GN arg clearpath_version_name).
if [[ -n "${WEB3_CLEARPATH_VERSION_NAME:-}" ]]; then
  printf '%s' "$WEB3_CLEARPATH_VERSION_NAME" | grep -Eq '^[0-9][A-Za-z0-9.+~-]*$' || { echo "bad WEB3_CLEARPATH_VERSION_NAME" >&2; exit 2; }
  GN+=("--gn=clearpath_version_name:\"$WEB3_CLEARPATH_VERSION_NAME\"")
fi
if [[ -z "${NOKEY:-}" ]]; then
  # public half only (config/harness-pubkey.txt, copied from the Linux build machine); the private key never leaves it
  [[ -z "${CLEARPATH_HARNESS_PUBKEY:-}" && -f "$M/config/harness-pubkey.txt" ]] && CLEARPATH_HARNESS_PUBKEY=$(cat "$M/config/harness-pubkey.txt")
  [[ -n "${CLEARPATH_HARNESS_PUBKEY:-}" ]] || { echo "CLEARPATH_HARNESS_PUBKEY not set (see header)" >&2; exit 3; }
  GN+=("--gn=web3_harness_public_key:\"$CLEARPATH_HARNESS_PUBKEY\"")
fi
[[ -n "$TARGET" ]] && GN+=("--target=$TARGET")
mkdir -p "$M/logs"; LOG="$M/logs/build-$LABEL.log"
cd "$SRC/brave" || exit 2
#//brave/build/version.gni (gitignored) carries chrome_version_string, made by
# version.py gen from chrome/VERSION + the chrome/VERSION.chromium sidecar (apply_patches refreshes the sidecar from git
# HEAD; gen is re-run on the Mac so the framework carries the current Chromium version string). Written only when it changes.
python3 build/util/version.py gen "$SRC/chrome/VERSION" || { echo "version.py gen failed" >&2; exit 3; }
grep -q "chrome_version_string = \"$(sed -n 's/^MAJOR=//p' "$SRC/chrome/VERSION.chromium").$(sed -n 's/^MINOR=//p' "$SRC/chrome/VERSION.chromium").$(sed -n 's/^BUILD=//p' "$SRC/chrome/VERSION.chromium").$(sed -n 's/^PATCH=//p' "$SRC/chrome/VERSION.chromium")\"" build/version.gni \
  || { echo "REFUSED: build/version.gni does not carry the sidecar's Chromium version" >&2; exit 3; }
START=$(date +%s)
echo "mbuild $F $LABEL commit=$(git rev-parse HEAD) out=out/$OUT start=$(date -u +%FT%TZ)" > "$LOG"
pnpm run build "$CONFIG" -C "$SRC/out/$OUT" --target_os=mac --target_arch=arm64 "${GN[@]}" >> "$LOG" 2>&1
RC=$?
if grep -a -q "Build argument has no effect" "$LOG"; then echo "REFUSED: a build argument had no effect" | tee -a "$LOG"; RC=5; fi
echo "exit=$RC seconds=$(( $(date +%s) - START ))" >> "$LOG"; tail -1 "$LOG"; exit $RC
