#!/usr/bin/env bash
# Every switch in core/config/gn-args.txt must still be a real GN build argument of the checked-out Brave/Chromium,
# and must have the wanted value in the given output folder. Why: when Brave turns a switch (such as
# enable_email_aliases) into a plain variable, GN only prints "Build argument has no effect", the layer is compiled
# back in, and privacy-defaults-test still passes (it compares the args FILE, which still has the line).
#   core/scripts/check-gn-args.sh [out dir name, default: the flavor's]     exit 0 ok, 1 a switch is dead or wrong
set -u
. "$(dirname "${BASH_SOURCE[0]}")/env.sh"
OUT="$WEB3_SRC/out/${1:-$WEB3_OUT_NAME}"
GN="$WEB3_SRC/buildtools/linux64/gn"
# An output folder that has its args.gn but was never generated (a new checkout, a new
# folder) would make this check fail with "Not a build directory". It is generated first by ClearPath's own build.sh with one
# tiny target (a generated header): Brave writes args_generated.gni and runs gn gen with the project's arguments, as a
# real build does. Plain "gn gen" cannot: Brave's args.gn imports args_generated.gni, which only its build writes.
if [ -f "$OUT/args.gn" ] && [ ! -f "$OUT/build.ninja" ]; then
  case "$(basename "$OUT")" in Static) FL=dev ;; LocalTest) FL=localtest ;; Release) FL=release ;; *) FL= ;; esac
  [ -n "$FL" ] || { echo "cannot generate $OUT (unknown output folder)" >&2; exit 2; }
  echo "== $OUT was never generated: build.sh ($FL) with one generated header only"
  WEB3_FLAVOR=$FL WEB3_EVIDENCE="${WEB3_EVIDENCE:-$OUT}" "$WEB3_CORE_ROOT/scripts/build.sh" gn-prepare-$FL \
      brave/components/web3_flavor:buildflags > "$OUT/.gn-prepare-by-check.log" 2>&1 ||
    { echo "generating $OUT failed (see $OUT/.gn-prepare-by-check.log)" >&2; tail -5 "$OUT/.gn-prepare-by-check.log" >&2; exit 2; }
fi
# gn prints its ERROR on stdout, so a bare "gn args failed" would hide the cause, and the safe-stop then restores the tree.
# On failure the check writes everything needed to find the cause into its own output (the pipeline's run log), BEFORE the restore:
# gn version, checkout heads, args.gn, args_generated.gni, gn's full output, a `gn gen` into a scratch folder (deleted
# after) and the installed vs expected clang / Rust toolchains.
gn_failure_evidence() {
  echo "==== GN FAILURE EVIDENCE ($(date -u +%FT%TZ)) out=$OUT"
  echo "-- gn: $("$GN" --version 2>&1)"
  echo "-- src HEAD: $(git -C "$WEB3_SRC" rev-parse HEAD 2>&1) $(git -C "$WEB3_SRC" describe --tags --exact-match 2>/dev/null)"
  echo "-- brave HEAD: $(git -C "$WEB3_SRC/brave" rev-parse HEAD 2>&1)"
  echo "-- $OUT/args.gn:"; cat "$OUT/args.gn" 2>&1
  echo "-- $OUT/args_generated.gni ($(stat -c %y "$OUT/args_generated.gni" 2>&1)):"; cat "$OUT/args_generated.gni" 2>&1
  echo "-- gn args --list (stdout + stderr, rc=$1):"; head -c 200000 "$GNOUT"; head -c 50000 "$GNERR"
  echo "-- clang installed: $(cat "$WEB3_SRC/third_party/llvm-build/Release+Asserts/cr_build_revision" 2>&1)"
  echo "-- clang expected:  $(grep -E '^CLANG_(SUB_)?REVISION' "$WEB3_SRC/tools/clang/scripts/update.py" 2>&1 | tr '\n' ' ')"
  echo "-- rust installed:  $(head -1 "$WEB3_SRC/third_party/rust-toolchain/VERSION" 2>&1)"
  echo "-- rust expected:   $(grep -E '^RUST_(SUB_)?REVISION' "$WEB3_SRC/tools/rust/update_rust.py" 2>&1 | tr '\n' ' ')"
  local G; G=$(mktemp -d "$WEB3_SRC/out/.gn-fail-gen.XXXXXX")
  cp "$OUT/args.gn" "$G/args.gn" 2>/dev/null
  echo "-- gn gen into scratch folder $G (same args.gn; deleted after):"
  (cd "$WEB3_SRC" && timeout 600 "$GN" gen "$G" 2>&1) | head -c 100000; echo "gn gen rc=${PIPESTATUS[0]}"
  rm -rf "$G"
  echo "==== END GN FAILURE EVIDENCE"
}
GNOUT=$(mktemp); GNERR=$(mktemp); trap 'rm -f "$GNOUT" "$GNERR"' EXIT
(cd "$WEB3_SRC" && "$GN" args "$OUT" --list --short) >"$GNOUT" 2>"$GNERR"; rc=$?
if [ $rc -ne 0 ]; then
  echo "gn args failed for $OUT (rc=$rc); evidence follows" >&2
  gn_failure_evidence $rc >&2
  exit 2
fi
LIST=$(cat "$GNOUT")
bad=0
while read -r line; do
  [[ -z "$line" || "$line" == \#* ]] && continue
  k=${line%%=*}; v=${line#*=}
  have=$(printf '%s\n' "$LIST" | awk -v k="$k" '$1 == k { sub(/^[^=]*= /, ""); print; exit }')
  if [ -z "$have" ]; then echo "DEAD   $k: not a build argument of this checkout (the setting has no effect)"; bad=1
  elif [ "$have" != "$v" ]; then echo "WRONG  $k = $have (want $v)"; bad=1
  else echo "ok     $k = $have"; fi
done < "${WEB3_GN_ARGS_FILE:-$WEB3_CORE_ROOT/config/gn-args.txt}"
exit $bad
