#!/bin/bash
# msave-grit.sh <MacRelease|MacDev> <dest dir (must not exist)> <identity> <expected brave commit>
# Runs on the Linux build machine, reads the Mac over ssh (read-only, no lock; do not run while a build writes gen/). Saves out/<cfg>/gen/**/grit/*.h with
# relative paths + GRIT-GEN.json. Exit 0 = saved; 2 = refused or tool error (never a partial dir: copies into <dest>.partial, then renames).
set -u; PART=
die() { echo "msave-grit: $*" >&2; rm -rf "${PART:-/nonexistent-}" 2>/dev/null; exit 2; }
CFG=${1:-}; DEST=${2:-}; IDENT=${3:-}; WANT=${4:-}
[ -n "$CFG" ] && [ -n "$DEST" ] && [ -n "$IDENT" ] && [ -n "$WANT" ] || die "usage: msave-grit.sh <MacRelease|MacDev> <dest> <identity> <expected brave commit>"
case "$CFG" in MacRelease|MacDev) ;; *) die "bad cfg" ;; esac
K=${CP_MAC_KEY:-$HOME/.ssh/clearpath_mac_ed25519}; H=${CP_MAC_HOST:-builder@mac-builder.example}
SSH=(ssh -i "$K" -o BatchMode=yes -o ConnectTimeout=15 "$H")
[ ! -e "$DEST" ] && [ ! -e "$DEST.partial" ] || die "$DEST (or .partial) already exists: refused (never overwrite)"
HEAD_C=$("${SSH[@]}" "zsh -lc 'git -C ~/ClearPath-build.noindex/engine158/src/brave rev-parse HEAD'" 2>/dev/null) || die "cannot read the brave commit on the Mac"
case "$HEAD_C" in "$WANT"*) ;; *) die "Mac build tree is at brave $HEAD_C, not the identity's $WANT: refused" ;; esac
PART="$DEST.partial"; mkdir -p "$PART" || die "cannot create $PART"
"${SSH[@]}" "zsh -lc 'cd ~/ClearPath-build.noindex/engine158/src/out/$CFG/gen 2>/dev/null || exit 3; find . -path \"*/grit/*.h\" -type f -print | sort | tar -cf - -T -'" | tar -xf - -C "$PART"
RC=${PIPESTATUS[0]}; [ "$RC" = 0 ] || die "ssh/tar failed (rc $RC; 3 = no gen dir on the Mac)"
N=$(find "$PART" -type f -name '*.h' | wc -l)
[ "$N" -ge 50 ] || die "only $N headers saved (expected hundreds): refused"
( cd "$PART" && find . -type f -name '*.h' -print0 | sort -z | xargs -0 sha256sum > GRIT-MANIFEST.sha256 )
python3 -I - "$PART" "$IDENT" macos "$CFG" "$HEAD_C" "$N" <<'PY' || die "could not write GRIT-GEN.json"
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
