#!/usr/bin/env bash
# Is the build reproducible? Builds a SECOND copy of an existing build, from the same source tree and the same
# GN arguments, into its own output folder, and compares the two byte by byte.
#
#   core/scripts/repro-check.sh <out dir to reproduce> <new out name> <evidence dir>
#   e.g. WEB3_BRAVE_ROOT=<engine checkout> core/scripts/repro-check.sh Static Repro <dir>
#
# The second folder gets the first one's args.gn / args_generated.gni with only the folder name changed, then
# `gn gen` and the same build target (brave + chrome_crashpad_handler + the .pak / data files). Output in <evidence>:
#   hashes-<a>.txt, hashes-<b>.txt  sha256 of every packaged runnable file (the list build-deb.sh ships)
#   compare.txt                     identical / different per file, and for a different binary the first differing
#                                   ELF sections (llvm-readelf) so the cause can be named
# A different folder name is a deliberate part of the test: a reproducible build must not depend on where it is built.
# Takes as long as a full build. Run nothing else heavy beside it.
# Disk policy: the new folder must be named ReproCheck-<date>; the build takes turns with other
# builds through a shared build lock file and runs under nice -n 10; it refuses to start under 150 GB free; after
# the comparison the new folder's CONTENTS are deleted (purely regenerable) and REMOVED.txt keeps its args.gn and size,
# so the net disk growth is zero. Free space and times at start and end are written to <evidence>/disk-and-time.txt.
set -u
. "$(dirname "${BASH_SOURCE[0]}")/env.sh"
A=${1:?usage: repro-check.sh <out dir> <new out name> <evidence dir>}; B=${2:?}; EV=${3:?}
OA="$WEB3_SRC/out/$A"; OB="$WEB3_SRC/out/$B"
[ -f "$OA/args.gn" ] && [ -f "$OA/brave" ] || { echo "no finished build in $OA" >&2; exit 2; }
case "$B" in ReproCheck-*) ;; *) echo "the new folder must be named ReproCheck-<date>" >&2; exit 2 ;; esac
[ -e "$OB" ] && { echo "exists already: $OB (choose a new name; never reuse a folder)" >&2; exit 2; }
FREE_GB=$(( $(df --output=avail -k "$WEB3_SRC" | tail -1) / 1048576 ))
[ "$FREE_GB" -ge 150 ] || { echo "only $FREE_GB GB free: refusing (needs 150 GB)" >&2; exit 2; }
mkdir -p "$EV" "$OB"
LOCK="$WEB3_PROJECT_ROOT/tmp/ws-build.lock"
exec 9>"$LOCK"; echo "waiting for the build lock ($LOCK)…"; flock 9; echo "lock held $(date -u +%FT%TZ)"
echo "start $(date -u +%FT%TZ) free ${FREE_GB} GB" > "$EV/disk-and-time.txt"
# The build goes through Brave's own build command (it sets the environment Brave's build scripts need), with the
# same GN arguments core/scripts/build.sh passes; only the output folder differs (-C).
GN=()
while read -r line; do
  [[ -z "$line" || "$line" == \#* ]] && continue
  GN+=("--gn=${line%%=*}:${line#*=}")
done < "$WEB3_CORE_ROOT/config/gn-args.txt"
[[ "$WEB3_FLAVOR" == localtest ]] && GN+=('--gn=web3_build_flavor:"localtest"' "--gn=dcheck_always_on:false")
HARNESS_PUB=$(python3 "$WEB3_CORE_ROOT/scripts/harness-grant.py" pubkey) || { echo "no harness key" >&2; exit 3; }
GN+=("--gn=web3_harness_public_key:\"$HARNESS_PUB\"")
# The same version name as the build being reproduced (a different one would differ on purpose)
VN=$(sed -n 's/^clearpath_version_name="\(.*\)"$/\1/p' "$OA/args_generated.gni")
[[ -n "$VN" ]] && GN+=("--gn=clearpath_version_name:\"$VN\"")
cd "$WEB3_SRC/brave" || exit 2
S=$(date +%s)
{ echo "start $(date -u +%FT%TZ)"; nice -n 10 pnpm run build Static -C "$OB" "${GN[@]}"; echo "exit=$? seconds=$(( $(date +%s) - S ))"; } > "$EV/build-$B.log" 2>&1
diff <(grep -vE "_key=|api_key|client_(id|secret)" "$OA/args_generated.gni") <(grep -vE "_key=|api_key|client_(id|secret)" "$OB/args_generated.gni") > "$EV/args-diff.txt"; echo "args_generated.gni differences (API keys hidden): $(wc -l < "$EV/args-diff.txt") line(s)" >> "$EV/build-$B.log"
tail -1 "$EV/build-$B.log"
flock -u 9
grep -q "^exit=0 " "$EV/build-$B.log" || exit 5
FILES=(brave chrome_crashpad_handler resources.pak brave_resources.pak chrome_100_percent.pak chrome_200_percent.pak
       brave_100_percent.pak brave_200_percent.pak icudtl.dat snapshot_blob.bin v8_context_snapshot.bin libEGL.so
       libGLESv2.so libvk_swiftshader.so libvulkan.so.1 vk_swiftshader_icd.json libqt5_shim.so libqt6_shim.so)
for o in "$A" "$B"; do (cd "$WEB3_SRC/out/$o" && for f in "${FILES[@]}"; do [ -e "$f" ] && sha256sum "$f"; done; \
  find locales -type f -name '*.pak' | sort | xargs sha256sum) > "$EV/hashes-$o.txt"; done
RE="$WEB3_SRC/third_party/llvm-build/Release+Asserts/bin/llvm-readelf"
{ echo "reproducibility: out/$A vs out/$B ($(date -u +%FT%TZ)), source $(git -C "$WEB3_SRC/brave" rev-parse HEAD)"
  same=0; diff=0
  while read -r h f; do
    h2=$(grep "  $f\$" "$EV/hashes-$B.txt" | cut -d' ' -f1)
    if [ "$h" = "$h2" ]; then echo "IDENTICAL  $f"; same=$((same+1)); else echo "DIFFERENT  $f"; diff=$((diff+1)); fi
  done < "$EV/hashes-$A.txt"
  echo "= $same identical, $diff different"
  if ! cmp -s "$OA/brave" "$OB/brave"; then
    echo "-- brave differs: per-section hashes (first 40 differing)"
    for o in "$OA" "$OB"; do "$RE" -S -W "$o/brave" | awk '$1 ~ /^\[/ {print}' > "$EV/sections-$(basename "$o").txt"; done
    python3 - "$OA/brave" "$OB/brave" "$EV/sections-$A.txt" <<'PY'
import sys, hashlib, re
a, b, secs = sys.argv[1:4]
fa, fb = open(a, "rb"), open(b, "rb")
n = 0
for line in open(secs):
    m = re.match(r"\s*\[\s*\d+\]\s+(\S+)\s+\S+\s+[0-9a-f]+\s+([0-9a-f]+)\s+([0-9a-f]+)", line)
    if not m: continue
    name, off, size = m.group(1), int(m.group(2), 16), int(m.group(3), 16)
    fa.seek(off); fb.seek(off); ha = hashlib.sha256(fa.read(size)).hexdigest(); hb = hashlib.sha256(fb.read(size)).hexdigest()
    if ha != hb:
        print(f"   section {name} size {size} differs"); n += 1
        if n >= 40: break
print(f"   {n} section(s) differ (offsets compared in place; a section that moved shows as different)")
PY
  fi; } > "$EV/compare.txt"
cat "$EV/compare.txt" | tail -25
# Disk policy: keep the evidence, delete only this check's own output folder's contents (regenerable).
SIZE=$(du -sh "$OB" | cut -f1)
{ echo "out/$B removed after the reproducibility comparison ($(date -u +%FT%TZ)); it held $SIZE; evidence: $EV"; echo "--- args.gn"; cat "$OB/args.gn"; echo "--- args_generated.gni (keys and values; API keys left out)"; grep -vE "_key=|api_key|client_(id|secret)" "$OB/args_generated.gni"; } > "$EV/REMOVED.txt"
case "$OB" in */src/out/ReproCheck-*) find "$OB" -mindepth 1 -delete && cp "$EV/REMOVED.txt" "$OB/REMOVED.txt" ;; esac
echo "end $(date -u +%FT%TZ) free $(( $(df --output=avail -k "$WEB3_SRC" | tail -1) / 1048576 )) GB; out/$B held $SIZE (contents deleted)" >> "$EV/disk-and-time.txt"
cat "$EV/disk-and-time.txt"
