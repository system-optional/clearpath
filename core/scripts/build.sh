#!/usr/bin/env bash
# Builds the browser, or one named target, with the project's GN arguments.
#   scripts/build.sh <label>                       # the browser
#   scripts/build.sh <label> <gn target>[,<more>]  # e.g. the unit tests:
#       brave/components/web3_resolver:web3_resolver_unittests
# WEB3_FLAVOR=localtest builds the LOCAL TEST build (release-style: debug
# self-checks off) into its own output folder; the default is the DEV build.
# A timed log goes to $WEB3_EVIDENCE/build-<label>.log
set -u
. "$(dirname "${BASH_SOURCE[0]}")/env.sh"
# Every Chromium build runs inside a CPU / memory budget (a systemd user scope), so it
# can never take the whole computer. core/scripts/resource-scope.sh explains the numbers.
if [[ -z "${WEB3_IN_RESOURCE_SCOPE:-}" ]]; then
  exec "$WEB3_CORE_ROOT/scripts/resource-scope.sh" build "$0" "$@"
fi
LABEL=${1:?usage: build.sh <label> [target]}
TARGET=${2:-}
GN=()
while read -r line; do
  [[ -z "$line" || "$line" == \#* ]] && continue
  GN+=("--gn=${line%%=*}:${line#*=}")
done < "$WEB3_CORE_ROOT/config/gn-args.txt"
# The address table compiled into the browser must be the one the shared
# network contract states (section 6): the build stops if they differ.
python3 "$WEB3_CORE_ROOT/scripts/gen-netrule-table.py" --check \
    --out "$WEB3_SRC/brave/components/web3_netrule/address_table.inc" \
    --vectors "$WEB3_CORE_ROOT/tests/vectors/netrule-vectors.json" \
    --excerpt "$WEB3_CORE_ROOT/data/netrule/NPC1_SECTION6.md" > /dev/null || { echo "the address table does not match the contract text: not building" >&2; exit 3; }
# Every string override must keep the placeholders of the string it replaces.
python3 "$WEB3_CORE_ROOT/branding/check-override-placeholders.py" "$WEB3_SRC" > /dev/null || { echo "a string override lost a placeholder (core/branding/check-override-placeholders.py): not building" >&2; exit 3; }
CONFIG=Static
if [[ "$WEB3_FLAVOR" == release ]]; then
  # RELEASE: Brave's official configuration. It never carries a test-harness key (the
  # flavour's own assert also refuses one). Brave's services are compiled out of ClearPath, but Brave's build files
  # still demand their keys to be non-empty: placeholders, used by nothing.
  CONFIG=Release; WEB3_NO_HARNESS_KEY=1
  GN+=('--gn=web3_build_flavor:"release"' '--gn=brave_services_key:"clearpath-no-brave-services"'
       '--gn=service_key_aichat:"clearpath-placeholder"' '--gn=service_key_stt:"clearpath-placeholder"'
       '--gn=service_key_search:"clearpath-placeholder"' '--gn=enable_updater:false' '--gn=enable_crash_dialog:false'
       '--gn=brave_channel:""')  # "" = stable: Brave's Linux channel list has no "release"
  # The protection-rules key of an internal release CANDIDATE: the published development key, and the window says so. A build for publication passes WEB3_RELEASE_RULES_KEY=<the
  # production public key> instead.
  if [[ -n "${WEB3_RELEASE_RULES_KEY:-}" ]]; then GN+=("--gn=web3_release_rules_key:\"$WEB3_RELEASE_RULES_KEY\"")
  else GN+=('--gn=web3_release_candidate:true'); fi
elif [[ "$WEB3_FLAVOR" == localtest ]]; then
  # LOCAL TEST = the same configuration with debug self-checks off. NOT
  # Brave's official configuration, and not a release.
  GN+=('--gn=web3_build_flavor:"localtest"' "--gn=dcheck_always_on:false")
fi
# WEB3_CLEARPATH_VERSION_NAME=<package version> -> the browser shows it (GN arg clearpath_version_name;
# chrome://version, About, Settings, chrome://flags, --version). Unset = the engine's numbers, as before. Display only.
if [[ -n "${WEB3_CLEARPATH_VERSION_NAME:-}" ]]; then
  printf '%s' "$WEB3_CLEARPATH_VERSION_NAME" | grep -Eq '^[0-9][A-Za-z0-9.+~-]*$' || { echo "bad WEB3_CLEARPATH_VERSION_NAME" >&2; exit 2; }
  GN+=("--gn=clearpath_version_name:\"$WEB3_CLEARPATH_VERSION_NAME\"")
fi
# The PUBLIC key of this machine's test harness. Test-only switches are honoured only for a run that carries a grant
# signed with the private key (core/.harness/, never packaged). WEB3_NO_HARNESS_KEY=1 builds without one: such a
# binary honours no test-only switch at all (what a release would be).
if [[ -z "${WEB3_NO_HARNESS_KEY:-}" ]]; then
  HARNESS_PUB=$(python3 "$WEB3_CORE_ROOT/scripts/harness-grant.py" pubkey) || { echo "no harness key" >&2; exit 3; }
  GN+=("--gn=web3_harness_public_key:\"$HARNESS_PUB\"")
fi
[[ -n "$TARGET" ]] && GN+=("--target=$TARGET")
# Resource limits: at most WEB3_BUILD_JOBS compiles at a time (default 12,
# to leave the machine usable); WEB3_BUILD_JOBS=0 leaves siso's own default.
[[ "${WEB3_BUILD_JOBS:-12}" != 0 ]] && GN+=("--ninja=j:${WEB3_BUILD_JOBS:-12}")
# WEB3_KEEP_GOING=1: report every compile error, not only the first.
[[ -n "${WEB3_KEEP_GOING:-}" ]] && GN+=("--ninja=k:0")
cd "$WEB3_SRC/brave" || exit 2
mkdir -p "$WEB3_EVIDENCE"
LOG="$WEB3_EVIDENCE/build-$LABEL.log"
START=$(date +%s)
pnpm run build "$CONFIG" -C "$WEB3_OUT" "${GN[@]}" > "$LOG" 2>&1
RC=$?
# A ClearPath build argument the engine no longer knows is silently ignored by gn ("Build argument
# has no effect"): on a newer Brave enable_email_aliases is no longer an argument and the layer it switches off would be
# compiled back in. Such a build is refused here, so a renamed or removed argument is noticed at once.
if grep -a -q "Build argument has no effect" "$LOG"; then
  echo "REFUSED: a build argument had no effect (see the gn warning in $LOG); fix core/config/gn-args.txt or the hook" | tee -a "$LOG"
  grep -a -A3 "Build argument has no effect" "$LOG" | head -12
  RC=5
fi
echo "exit=$RC seconds=$(( $(date +%s) - START ))" >> "$LOG"
tail -1 "$LOG"
exit $RC
