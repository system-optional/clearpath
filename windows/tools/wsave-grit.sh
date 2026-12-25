#!/bin/bash
# wsave-grit.sh <WinRelease|WinDev> <dest dir (must not exist)> <identity> <expected brave commit>
# Saves out/<cfg>/gen/**/grit/*.h (generated string-id headers, small) with relative paths + GRIT-GEN.json, so the brand scans can use this
# build's own IDS_ numbers (--grit-gen <dest>). Read-only on the build tree. Run it right after that identity's own build.
# Exit 0 = saved; 2 = refused or tool error (never a partial dir: copies into <dest>.partial, then renames).
set -u; PART=
die() { echo "wsave-grit: $*" >&2; rm -rf "${PART:-/nonexistent-}" 2>/dev/null; exit 2; }
CFG=${1:-}; DEST=${2:-}; IDENT=${3:-}; WANT=${4:-}
[ -n "$CFG" ] && [ -n "$DEST" ] && [ -n "$IDENT" ] && [ -n "$WANT" ] || die "usage: wsave-grit.sh <WinRelease|WinDev> <dest> <identity> <expected brave commit>"
W="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
case "$CFG" in WinRelease|WinDev) ;; *) die "bad cfg" ;; esac
SRC="$W/engine158/src"; GEN="$SRC/out/$CFG/gen"
[ -d "$GEN" ] || die "no $GEN: nothing to save (build first)"
[ ! -e "$DEST" ] && [ ! -e "$DEST.partial" ] || die "$DEST (or .partial) already exists: refused (never overwrite)"
HEAD_C=$(git -C "$SRC/brave" rev-parse HEAD 2>/dev/null) || die "cannot read the brave commit"
case "$HEAD_C" in "$WANT"*) ;; *) die "build tree is at brave $HEAD_C, not the identity's $WANT: refused" ;; esac
PART="$DEST.partial"; mkdir -p "$PART" || die "cannot create $PART"
( cd "$GEN" && find . -path '*/grit/*.h' -type f -print0 | sort -z | tar --null -T - -cf - ) | tar -xf - -C "$PART" || die "copy failed"
N=$(find "$PART" -type f -name '*.h' | wc -l)
[ "$N" -ge 50 ] || die "only $N headers saved (expected hundreds): refused"
( cd "$PART" && find . -type f -name '*.h' -print0 | sort -z | xargs -0 sha256sum > GRIT-MANIFEST.sha256 )
python3 -I - "$PART" "$IDENT" windows "$CFG" "$HEAD_C" "$N" <<'PY' || die "could not write GRIT-GEN.json"
import hashlib, json, os, sys, datetime
d, ident, plat, cfg, commit, n = sys.argv[1:7]
lst = sorted((os.path.relpath(os.path.join(r, f), d), os.path.getsize(os.path.join(r, f)))
             for r, _, fs in os.walk(d) for f in fs if f.endswith(".h"))
h = hashlib.sha256("".join("%s %d\n" % x for x in lst).encode()).hexdigest()
json.dump({"identity": ident, "platform": plat, "cfg": cfg, "brave_commit": commit, "h_files": int(n),
           "sorted_list_sha256": h, "saved_utc": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")},
          open(os.path.join(d, "GRIT-GEN.json"), "w"), indent=1)
PY
mv "$PART" "$DEST" || die "rename failed"
echo "saved $N grit headers from $CFG at brave ${HEAD_C:0:12} to $DEST"
