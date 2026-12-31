#!/usr/bin/env bash
# Builds the .deb of ONE of the two local builds from its build output. No root needed.
#   packaging/linux/build-deb.sh dev          -> out/clearpath-dev_<version>_amd64.deb        (from out/Static)
#   packaging/linux/build-deb.sh localtest    -> out/clearpath-localtest_<version>_amd64.deb  (from out/LocalTest)
#   packaging/linux/build-deb.sh release      -> out/clearpath_<version>_amd64.deb            (from out/Release)
# The RELEASE package "clearpath" (the product: Brave's
# official configuration, no test-harness key). An internal release CANDIDATE (web3_release_candidate, the protection
# rules signed with the development key) says so in its window, its package description and its build-info.json; it
# is never published. It shares no path with clearpath-dev / clearpath-localtest and declares no conflict with them.
#   WEB3_PKG_VERSION=<v>  (release only) use this package version instead of the default; the default is
#                         0.3.0~rc<UTC date.time>+<commit> for a candidate, 0.3.0+<UTC date.time>.<commit> otherwise.
# The package Provides / Replaces / Conflicts its former name web3-browser-{dev,localtest}, so installing it
# replaces that package; the browser moves the former profile folder
# (~/.config/web3-browser-<flavor>) to ~/.config/clearpath-<flavor> at its first start (never copies or deletes).
# One template (packaging/linux/template/), two outputs. The two packages share no path: each has its own install
# folder, launcher, desktop entry, icon, AppArmor profile and profile folder, so both can be installed and run at
# the same time, and installing, upgrading or removing one leaves the other alone.
#
# Layout of a package <pkg> (everything root:root, nothing writable by users, no setuid/setgid bit):
#   /opt/<pkg>/                 the browser (executable: clearpath)
#   /opt/<pkg>/build-info.json  what this build is: flavor, upstream tag, patch commit, GN arguments, hashes
#   /opt/<pkg>/clearpath-rules/ the signed protection rules file and the builder's report
#   /opt/<pkg>/clearpath-index/ the starter index of Web3 sites and its build report (required: see below)
#   /usr/bin/<pkg>              launcher (never adds --no-sandbox, never a test switch)
#   /etc/apparmor.d/<pkg>       AppArmor profile: user namespaces for that one executable (conffile)
#   /usr/share/applications/<pkg>.desktop   (no MimeType: never offered as the system's web browser)
#   /usr/share/icons/hicolor/{scalable,48x48,128x128,256x256}/apps/<pkg>.{svg,png}   placeholder launcher icon
#   /usr/share/doc/<pkg>/       copyright, README
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FLAVOR=${1:?usage: build-deb.sh dev|localtest|release}
OLDPKG=
case "$FLAVOR" in
  dev)       PKG=clearpath-dev;       OLDPKG=web3-browser-dev;       PRODUCT="ClearPath (DEV)";           MARK=DEV
             BUILD_KIND="DEV build: debug self-checks on." ;;
  localtest) PKG=clearpath-localtest; OLDPKG=web3-browser-localtest; PRODUCT="ClearPath (LOCAL TEST)"; MARK="LOCAL TEST"
             BUILD_KIND="LOCAL TEST build: release-style, debug self-checks off." ;;
  release)   PKG=clearpath;           PRODUCT="ClearPath";               MARK= ;;
  *) echo "usage: build-deb.sh dev|localtest|release" >&2; exit 2 ;;
esac
export WEB3_FLAVOR=$FLAVOR
. "$HERE/../../scripts/env.sh"
SRC="$WEB3_OUT"
OUT=${WEB3_DEB_OUT:-$HERE/out}   # WEB3_DEB_OUT: another output folder (tests of this script)
STAGE="$OUT/stage-$FLAVOR"
DEST="$STAGE/opt/$PKG"
# The binary says itself which build it is; a package is never made from the other build's output.
CANDIDATE=0; RULES_KEY=
if [ "$FLAVOR" = release ]; then
  # The release flavour's arguments are in the build folder's GN arguments (build.ts writes them there).
  ARGS="$SRC/args_generated.gni"
  grep -Eq '^web3_build_flavor ?= ?"release"' "$ARGS" && grep -Eq '^is_official_build ?= ?true' "$ARGS" \
    || { echo "the build in $SRC is not the release build (args_generated.gni)" >&2; exit 1; }
  grep -Eq '^web3_release_candidate ?= ?true' "$ARGS" && CANDIDATE=1
  RULES_KEY=$(sed -En 's/^web3_release_rules_key ?= ?"([0-9a-fA-F]*)"$/\1/p' "$ARGS")
  if [ $CANDIDATE = 1 ]; then
    MARK="RELEASE CANDIDATE"
    grep -a -q "RELEASE CANDIDATE" "$SRC/brave" || { echo "args say candidate, the binary does not" >&2; exit 1; }
    BUILD_KIND="Internal RELEASE CANDIDATE: protection rules signed with the public development key. Never published."
  else
    [ ${#RULES_KEY} = 64 ] || { echo "a release that is not a candidate needs web3_release_rules_key (64 hex digits)" >&2; exit 1; }
    ! grep -a -q "RELEASE CANDIDATE" "$SRC/brave" || { echo "args say release, the binary says candidate" >&2; exit 1; }
    BUILD_KIND="Release build."
  fi
else
  grep -a -q "ClearPath ($MARK)" "$SRC/brave" || { echo "the build in $SRC is not the $MARK build" >&2; exit 1; }
fi
# Only a release for publication drops "Not a release." (a release candidate is not one either).
NOT_A_RELEASE=" Not a release."; [ "$FLAVOR" = release ] && [ $CANDIDATE = 0 ] && NOT_A_RELEASE=
fill() { sed -e "s|@PKG@|$PKG|g" -e "s|@PRODUCT@|$PRODUCT|g" -e "s|@BUILD_KIND@|$BUILD_KIND|g" -e "s|@NOT_A_RELEASE@|$NOT_A_RELEASE|g" "$HERE/template/$1"; }

# The complete runnable set.
FILES=(chrome_crashpad_handler
       resources.pak brave_resources.pak chrome_100_percent.pak chrome_200_percent.pak brave_100_percent.pak brave_200_percent.pak
       icudtl.dat snapshot_blob.bin v8_context_snapshot.bin
       libEGL.so libGLESv2.so libvk_swiftshader.so libvulkan.so.1 vk_swiftshader_icd.json libqt5_shim.so libqt6_shim.so
       product_logo_48.png)
DIRS=(locales resources MEIPreload angledata hyphen-data PrivacySandboxAttestationsPreloaded IwaKeyDistribution)

# The brave-core release the checkout is built on: its package.json version (a nearest-tag lookup can find a project
# tag instead).
BRAVE_TAG=v$(python3 -c "import json;print(json.load(open('$WEB3_SRC/brave/package.json'))['version'])")
COMMIT=$(git -C "$WEB3_SRC/brave" rev-parse HEAD)
DIRTY=$(git -C "$WEB3_SRC/brave" status --porcelain --untracked-files=no | wc -l)
# WEB3_BUILD_COMMIT=<commit>: the commit the build folder was built from, when the checkout has moved on since (the
# shared checkout is merged into by other builds). It must name a commit of the checkout; the caller states it
# (the build script records it in the snapshot's COMMIT file).
if [ -n "${WEB3_BUILD_COMMIT:-}" ]; then
  COMMIT=$(git -C "$WEB3_SRC/brave" rev-parse --verify "${WEB3_BUILD_COMMIT}^{commit}") || { echo "unknown commit $WEB3_BUILD_COMMIT" >&2; exit 2; }
  DIRTY=0
fi
CHROMIUM=$(python3 -c "import json;print(json.load(open('$WEB3_SRC/brave/package.json'))['config']['projects']['chrome']['tag'])")
# Date and time (UTC) come before the commit, so that a later build always has a higher version: a commit id
# alone sorts at random, and installing a build whose id happens to sort lower would be a "downgrade" to apt.
if [ "$FLAVOR" = release ]; then
  if [ $CANDIDATE = 1 ]; then VERSION="0.3.0~rc$(date -u +%Y%m%d.%H%M)+${COMMIT:0:9}"
  # A build with the production rules key is packaged only under the version it is given; there is no default.
  else VERSION=; fi
  VERSION=${WEB3_PKG_VERSION:-$VERSION}
  [ -n "$VERSION" ] || { echo "build-deb: a production release needs WEB3_PKG_VERSION (the version the build was given); there is no default" >&2; exit 2; }
  # A package version must be valid for dpkg (it is also the file name).
  printf '%s' "$VERSION" | grep -Eq '^[0-9][A-Za-z0-9.+~]*$' || { echo "bad package version: $VERSION" >&2; exit 2; }
else
  VERSION="0.2.0~$FLAVOR$(date -u +%Y%m%d.%H%M)+${COMMIT:0:9}"
fi
[ "$DIRTY" = 0 ] || VERSION="$VERSION.dirty"

case "$STAGE" in "$OUT"/stage-*) rm -rf "$STAGE" ;; esac
install -d -m 0755 "$DEST" "$STAGE/usr/bin" "$STAGE/etc/apparmor.d" "$STAGE/usr/share/applications" \
  "$STAGE/usr/share/doc/$PKG" "$STAGE/usr/share/icons/hicolor/scalable/apps" "$STAGE/DEBIAN"

echo "== $PRODUCT: copying browser files from $SRC"
# The executable is stripped of debug symbols for the package (about 3 GB -> a few hundred MB). The hash of the
# unstripped build and of the packaged file are both recorded.
SRC_SHA=$(sha256sum "$SRC/brave" | cut -d' ' -f1)
# The RELEASE is stripped completely (also the symbol table, as Chrome's own packages are): 575 -> 379 MB, 23 MB less
# to download. Its stack traces then show addresses only; they are resolved with the unstripped
# build, whose SHA-256 is recorded in build-info.json (keep that build). DEV / LOCAL TEST keep their symbol tables.
STRIP=--strip-debug; [ "$FLAVOR" = release ] && STRIP=--strip-all
"$WEB3_SRC/third_party/llvm-build/Release+Asserts/bin/llvm-strip" $STRIP -o "$DEST/clearpath" "$SRC/brave"
for f in "${FILES[@]}"; do [ -e "$SRC/$f" ] || { echo "missing build file: $f" >&2; exit 1; }; cp -L "$SRC/$f" "$DEST/$f"; done
for d in "${DIRS[@]}"; do [ -d "$SRC/$d" ] && cp -rL "$SRC/$d" "$DEST/$d"; done
# locales/*.pak.info are build-time lists of resource names (for size tools), never read by the browser: 117 MB
# installed in the release, left out of it.
[ "$FLAVOR" = release ] && find "$DEST/locales" -name '*.pak.info' -delete
# --- upstream-key guard ---
# The staged tree must never hold Chromium's Reading Mode Google Docs helper manifest or any file with the start of a private
# RSA key (PKCS#8 text "MIIEvg" "IBADAN"). A stale out dir is the only way one can appear. Fails the package.
# upstream_key_guard <folder> [names of build-only sub-folders to skip, e.g. obj gen]. Linux and Mac pass none (the whole
# staged package is scanned); Windows has no staging folder, so it scans the whole out dir except its build-only folders.
upstream_key_guard() {
  local t=$1 hit x; shift
  local ex=() pr=()
  for x in "$@"; do ex+=(--exclude-dir="$x"); done
  if [ $# -gt 0 ]; then pr=(\( -false); for x in "$@"; do pr+=(-o -name "$x"); done; pr+=(\) -prune -o); fi
  [ -d "$t" ] || { echo "upstream-key guard: no such folder $t" >&2; return 2; }
  hit=$(find "$t" ${pr[@]+"${pr[@]}"} -name 'reading_mode_gdocs_helper_manifest.json' -print 2>/dev/null | head -3)
  [ -z "$hit" ] || { echo "upstream-key guard: the staged tree has $hit" >&2; return 1; }
  hit=$(command grep -rlaF ${ex[@]+"${ex[@]}"} "MIIEvg""IBADAN" "$t" 2>/dev/null | head -3) || true
  [ -z "$hit" ] || { echo "upstream-key guard: a staged file holds a private key: $hit" >&2; return 1; }
}
# --- end upstream-key guard ---
upstream_key_guard "$STAGE" || exit 5
PKG_SHA=$(sha256sum "$DEST/clearpath" | cut -d' ' -f1)

echo "== metadata"
if [ "$FLAVOR" = release ]; then ARGFILE="$SRC/args_generated.gni"; else ARGFILE="$WEB3_CORE_ROOT/config/gn-args.txt"; fi
python3 - "$ARGFILE" "$DEST/build-info.json" <<PY
import json, sys
args = {}
for line in open(sys.argv[1]):
    line = line.strip()
    if line and not line.startswith("#") and "=" in line:
        k, v = line.split("=", 1); args[k.strip()] = v.strip()
if "$FLAVOR" == "localtest":
    args["web3_build_flavor"] = '"localtest"'; args["dcheck_always_on"] = "false"
if "$FLAVOR" == "release":
    kind = ("Release (Brave's official configuration: is_official_build=true, ThinLTO, CFI; no test-harness key). "
            + "$BUILD_KIND")
else:
    kind = "Static (is_official_build=false) - $BUILD_KIND Not Brave's official configuration; not a release."
json.dump({"package": "$PKG", "flavor": "$FLAVOR", "product": "$PRODUCT", "version": "$VERSION",
           "release_candidate": ${CANDIDATE} == 1,
           "upstream": {"brave_core_tag": "$BRAVE_TAG", "chromium": "$CHROMIUM"},
           "patch_commit": "$COMMIT", "uncommitted_changes": $DIRTY != 0,
           "build": {"type": kind, "gn_args": args},
           "sha256": {"unstripped_build_executable": "$SRC_SHA", "packaged_executable": "$PKG_SHA"},
           "built_utc": "$(date -u +%FT%TZ)",
           # The no-downgrade check orders Linux packages by this number (build-info "release",
           # else a YYYYMMDD.HHMM in the version). The plain public version 1.0.0 has no date, so the number is the build time as
           # YYYYMMDDHHMM (the same form as the Windows/Mac packages); otherwise the second Linux update would be refused as "not newer".
           **({"release": int("$(date -u +%Y%m%d%H%M)")} if "$FLAVOR" == "release" else {})}, open(sys.argv[2], "w"), indent=1)
PY
# privacy-defaults.json is test data only (the browser never reads it): it is not shipped (core/config keeps it for the tests).
# Protection / Safe Rules: the signed rules file the browser reads at start (it looks for it beside its executable).
# It is checked here the way the browser checks it; a package is never built with a file that would be rejected.
RULES=${WEB3_RULES_FILE:-$WEB3_CORE_ROOT/rules/dist/clearpath-rules.cprs}
if [ "$FLAVOR" = release ] && [ $CANDIDATE = 0 ]; then
  # A release for publication accepts only files signed with the production key, for the release channel
  # (components/web3_protection/ruleset.cc); the file is checked against exactly that key.
  PATH="$WEB3_NODE_BIN:$PATH" node --input-type=module -e "
    import fs from 'node:fs'; import { verify } from '$WEB3_CORE_ROOT/rules/rules.mjs';
    const r = verify(fs.readFileSync(process.argv[1]), { 'clearpath-release-1': process.argv[2].toLowerCase() });
    if (r.error || r.metadata.channel !== 'release') { console.error('REJECTED: ' + (r.error || 'channel ' + r.metadata.channel)); process.exit(1); }
    console.log('OK  key ' + r.keyId + '  version ' + r.metadata.rules_version);" "$RULES" "$RULES_KEY" \
    || { echo "the protection rules file is not signed with this release's production key: $RULES" >&2; exit 1; }
  RULES_SIGNED_WITH="the PRODUCTION key (clearpath-release-1), release channel"
else
  PATH="$WEB3_NODE_BIN:$PATH" node "$WEB3_CORE_ROOT/rules/rules.mjs" verify "$RULES" || { echo "the protection rules file is missing or does not verify: $RULES" >&2; exit 1; }
  RULES_SIGNED_WITH="PUBLIC development key (clearpath-dev-1): proves the file is intact, not who made it"
fi
install -d -m 0755 "$DEST/clearpath-rules"
cp "$RULES" "$DEST/clearpath-rules/clearpath-rules.cprs"
cp "$(dirname "$RULES")/BUILD_REPORT.json" "$DEST/clearpath-rules/BUILD_REPORT.json"
RULES_SHA=$(sha256sum "$RULES" | cut -d' ' -f1)
python3 - "$DEST/build-info.json" "$RULES_SHA" "$RULES_SIGNED_WITH" <<PY
import json, sys
info = json.load(open(sys.argv[1]))
info["protection_rules"] = {"file": "clearpath-rules/clearpath-rules.cprs", "sha256": sys.argv[2],
                            "signed_with": sys.argv[3]}
json.dump(info, open(sys.argv[1], "w"), indent=1)
PY
# The starter index of Web3 sites, if one has been built (packaging never makes one: that is an Indexer run).
# Checked here the way the browser checks it; a package is never built with a file that would be refused.
# WEB3_STARTER_INDEX=<file> (+ optional WEB3_STARTER_REPORT=<its BUILD_REPORT.json>): carry THIS starter instead of
# core/index/dist's (for example a freshly refreshed index in another folder; dist/ is not
# touched). A named file that is missing is an error, never "no index". Checked below exactly like the default one.
# REQUIRED. A package is never built without a starter index that
# verifies and holds entries (a missing default file would give a package whose search starts empty). The packaged copy is checked again (same bytes, verifies, same entries) and, after the .deb is built, the copy
# inside the .deb too. WEB3_ALLOW_NO_STARTER_INDEX=1 (dev / localtest only; refused for release): a test package
# without one, recorded in its build-info.json (starter_index: null).
# WEB3_INDEX_DIST: another folder in place of core/index/dist (tests of this script).
STARTER="${WEB3_STARTER_INDEX:-${WEB3_INDEX_DIST:-$WEB3_CORE_ROOT/index/dist}/starter.cpix}"
STARTER_REPORT="${WEB3_STARTER_REPORT:-$(dirname "$STARTER")/BUILD_REPORT.json}"
[ -z "${WEB3_STARTER_INDEX:-}" ] || [ -f "$STARTER" ] || { echo "WEB3_STARTER_INDEX names no file: $STARTER" >&2; exit 1; }
starter_entries() {  # <file>: its entry count as the browser's rules count them, or nothing if it does not verify
  PATH="$WEB3_NODE_BIN:$PATH" node "$WEB3_CORE_ROOT/tests/tools/index-tool.mjs" check "$1" --dev-key 2>/dev/null \
    | python3 -c 'import json,sys; print(int(json.load(sys.stdin)["entries"]))' 2>/dev/null
}
STARTER_SHA=
if [ ! -f "$STARTER" ]; then
  if [ "${WEB3_ALLOW_NO_STARTER_INDEX:-}" = 1 ] && [ "$FLAVOR" != release ]; then
    echo "== NOTE: WEB3_ALLOW_NO_STARTER_INDEX=1: no starter index ($STARTER); this TEST package's search starts empty"
  else
    echo "no starter index at $STARTER: a package is not built without one (its search would start empty)." >&2
    echo "Build one with the Indexer, or name one with WEB3_STARTER_INDEX=<file>." >&2
    exit 1
  fi
else
  STARTER_ENTRIES=$(starter_entries "$STARTER" || true)
  [ -n "$STARTER_ENTRIES" ] || { echo "the starter index does not verify: $STARTER" >&2; exit 1; }
  [ "$STARTER_ENTRIES" -gt 0 ] || { echo "the starter index holds no entries: $STARTER" >&2; exit 1; }
  install -d -m 0755 "$DEST/clearpath-index"
  cp "$STARTER" "$DEST/clearpath-index/starter.cpix"
  cmp -s "$STARTER" "$DEST/clearpath-index/starter.cpix" || { echo "the starter index was not copied intact" >&2; exit 1; }
  [ "$(starter_entries "$DEST/clearpath-index/starter.cpix" || true)" = "$STARTER_ENTRIES" ] \
    || { echo "the packaged starter index does not verify" >&2; exit 1; }
  [ -f "$STARTER_REPORT" ] && cp "$STARTER_REPORT" "$DEST/clearpath-index/BUILD_REPORT.json"
  STARTER_SHA=$(sha256sum "$STARTER" | cut -d' ' -f1)
  echo "== starter index: $STARTER_ENTRIES entries, sha256 $STARTER_SHA"
fi
python3 - "$DEST/build-info.json" "$STARTER_SHA" <<PY
import json, sys
info = json.load(open(sys.argv[1]))
info["starter_index"] = ({"file": "clearpath-index/starter.cpix", "sha256": sys.argv[2],
                          "signed_with": "PUBLIC development index key: proves the file is intact, not who made it"}
                         if sys.argv[2] else None)
json.dump(info, open(sys.argv[1], "w"), indent=1)
PY
fill wrapper > "$STAGE/usr/bin/$PKG"
fill apparmor-profile > "$STAGE/etc/apparmor.d/$PKG"
# The profile must parse (checked without loading it into the kernel; no root needed).
if command -v apparmor_parser >/dev/null 2>&1; then
  apparmor_parser -Q -K -T "$STAGE/etc/apparmor.d/$PKG" >/dev/null || { echo "the AppArmor profile does not parse" >&2; exit 1; }
fi
fill desktop > "$STAGE/usr/share/applications/$PKG.desktop"
# Launcher icons: placeholders, a different colour and mark per build
# (packaging/linux/make-icons.py). The same artwork is compiled into the browser as its window icon.
# The artwork files keep their earlier names (made by make-icons.py); installed under the new name.
# The release's icons are the ClearPath app icon itself, with no label (make-icons.py <dir> release).
ICON=${OLDPKG:-$PKG}
install -m 0644 "$HERE/icons/$ICON.svg" "$STAGE/usr/share/icons/hicolor/scalable/apps/$PKG.svg"
for size in 48 128 256; do
  install -d -m 0755 "$STAGE/usr/share/icons/hicolor/${size}x${size}/apps"
  install -m 0644 "$HERE/icons/$ICON-$size.png" "$STAGE/usr/share/icons/hicolor/${size}x${size}/apps/$PKG.png"
done
if [ "$FLAVOR" = release ]; then
  if [ $CANDIDATE = 1 ]; then
    ABOUT="An internal release candidate: built exactly as the release, but its
protection rules are signed with the PUBLIC development key, and its window
says \"RELEASE CANDIDATE\". It is for testing and is never published."
  else
    ABOUT="The ClearPath release."
  fi
  cat > "$STAGE/usr/share/doc/$PKG/README" <<TXT
$PRODUCT, a Web3-only browser. $BUILD_KIND
$ABOUT
It installs next to an existing Chrome or Chromium and shares nothing with it.
It does not register itself as a handler for ordinary web links.
@@CLEARPATH_UPDATES_PARAGRAPH@@
Expat and NSS are not part of this package: they come from Ubuntu (libexpat1,
libnss3) and are fixed by Ubuntu's own security updates.
TXT
  cat >> "$STAGE/usr/share/doc/$PKG/README" <<TXT

Start:      $PKG
Data:       ~/.config/$PKG   (never removed by the package, also not by purge;
            the browser refuses to open a folder a newer version wrote)
Remove:     sudo apt remove $PKG      (purge also drops the AppArmor profile)
Build info: /opt/$PKG/build-info.json
TXT
else
cat > "$STAGE/usr/share/doc/$PKG/README" <<TXT
$PRODUCT. $BUILD_KIND
Not a release: it has no updater and no release signature, and parts of the
interface still carry upstream artwork and names. It exists so that the browser
can be run and tested with Chromium's sandbox ON from a root-owned install
path. It installs next to an existing Chrome or Chromium, and next to the other
local build of this browser, and shares nothing with any of them. It does not
register itself as a handler for ordinary web links.

Start:      $PKG
Data:       ~/.config/$PKG   (never removed by the package; this build refuses
            to open the other build's folder, or one a newer version wrote)
Remove:     sudo apt remove $PKG      (purge also drops the AppArmor profile)
Build info: /opt/$PKG/build-info.json
TXT
fi
if [ "$FLAVOR" = release ]; then COPY_WHAT="$PRODUCT, the ClearPath browser."; else COPY_WHAT="$PRODUCT, a test build of the ClearPath browser."; fi
cat > "$STAGE/usr/share/doc/$PKG/copyright" <<TXT
$COPY_WHAT
Copyright (c) 2026 System: Optional (project-specific code, MPL-2.0).
Based on brave-core $BRAVE_TAG (MPL-2.0, https://github.com/brave/brave-core)
and Chromium $CHROMIUM (BSD-3-Clause and others, https://www.chromium.org).
Project-specific code is under MPL-2.0.
Every third-party licence is listed in the browser at clearpath://credits
(the same page as chrome://credits). The full texts of the
two main licences follow at the end of this file.

Protection rules (/opt/$PKG/clearpath-rules/clearpath-rules.cprs) are built from
public lists, with the rules this engine cannot use or ClearPath does not allow
(page rewriting) left out
(/opt/$PKG/clearpath-rules/BUILD_REPORT.json):
  EasyList and EasyPrivacy, (c) The EasyList authors (https://easylist.to/),
    dual-licensed GPL-3.0-or-later / CC BY-SA 3.0-or-later. The lists as used
    here are available under the same terms.
  polkadot-js/phishing (https://github.com/polkadot-js/phishing), Apache-2.0
    (full text: /usr/share/common-licenses/Apache-2.0).
  Phishing.Database (https://github.com/Phishing-Database/Phishing.Database),
    MIT, (c) 2018-2025 Mitchell Krog, Nissar Chababy.
  urlhaus-filter (https://gitlab.com/malware-filter/urlhaus-filter), MIT /
    CC0-1.0; data from URLhaus (abuse.ch), CC0-1.0.
  ScamSniffer scam-database (https://github.com/scamsniffer/scam-database),
    GPL-3.0 (full text: /usr/share/common-licenses/GPL-3). The list as used
    here is available under the same terms at that address.

Downloaded while the browser runs (automatic updates; nothing of them is in
this package): the lists above from their projects, MetaMask
eth-phishing-detect (https://github.com/MetaMask/eth-phishing-detect, DBAD
Public License 1.2, (c) 2018 kumavis), and Chromium's certificate data
(revocation list, Chrome Root Store, key pins) from Google's update server,
under Google's terms for that data.
TXT
# One licence file in every package: when the engine tree has the credits inputs, the
# licence body is the generated LICENSE.txt (core/packaging/common/make-license.py, the same bytes in every package); exit 3 =
# the tree predates the credits inputs, so the old body below is used unchanged.
LICENSE_GEN="$(cd "$(dirname "${BASH_SOURCE[0]}")/../common" && pwd)/make-license.py"
LICENSE_TXT="$(mktemp)"; LICENSE_RC=0
python3 -I "$LICENSE_GEN" "$WEB3_SRC" "$LICENSE_TXT" || LICENSE_RC=$?
if [ "$LICENSE_RC" -eq 0 ]; then
  { printf '\n'; cat "$LICENSE_TXT"; } >> "$STAGE/usr/share/doc/$PKG/copyright"
  cp "$LICENSE_TXT" "$STAGE/usr/share/doc/$PKG/LICENSE.txt"
elif [ "$LICENSE_RC" -ne 3 ]; then
  echo "make-license.py failed (exit $LICENSE_RC)" >&2; rm -f "$LICENSE_TXT"; exit 1
else
# The full texts of the upstream licences, not a pointer only.
{ printf '\n==============================================================================\n'
  printf 'brave-core and the project-specific code: Mozilla Public License 2.0\n'
  printf '==============================================================================\n\n'
  cat "$WEB3_SRC/brave/LICENSE"
  printf '\n==============================================================================\n'
  printf 'Chromium: BSD-3-Clause (the licence of the Chromium code itself; the licences of\n'
  printf 'the third-party code it contains are on the credits page named above)\n'
  printf '==============================================================================\n\n'
  cat "$WEB3_SRC/LICENSE"
} >> "$STAGE/usr/share/doc/$PKG/copyright"
fi
rm -f "$LICENSE_TXT"
grep -q "Mozilla Public License Version 2.0" "$STAGE/usr/share/doc/$PKG/copyright" && grep -q "The Chromium Authors" "$STAGE/usr/share/doc/$PKG/copyright" || { echo "the licence texts are missing from the copyright file" >&2; exit 1; }

# Installed browsers update through ClearPath's OWN updater (the clearpath-updater package), never
# through Ubuntu's apt / unattended-upgrades settings. The browser package therefore ships
# NONE of the apt files that earlier test packages carried (sources.list.d/<pkg>.sources, preferences.d/<pkg>, apt.conf.d/52<pkg>-unattended-
# upgrades), no keyring under /usr/share/keyrings and no <pkg>-rollback; the maintainer scripts remove those 3 files where an
# earlier test package left them (rm_conffile, template/preinst|postinst|postrm). A release package with a channel
# DEPENDS on clearpath-updater, which carries ClearPath's channel and key in its own folder, checks it by itself and
# installs, repairs and rolls back ClearPath (sudo clearpath-update rollback | resume). The
# channel is resolved and CHECKED by update-channel.sh, and a PUBLIC release package is refused without a verified
# production channel (the package records which channel its updater must carry, in build-info.json).
CH_STATUS=none; CH_URL=; CH_FPR=; CH_NOTE="not a release package: no updater"
UPDATER_DEP=
if [ "$FLAVOR" = release ]; then
  CH_KIND=candidate; [ $CANDIDATE = 0 ] && CH_KIND=public
  CH_OUT=$("$HERE/update-channel.sh" "$CH_KIND") || { echo "refusing to build: no verified update channel for a public package (update-channel.sh)" >&2; exit 1; }
  eval "$CH_OUT"
  echo "== update channel: $CH_STATUS ($CH_NOTE)"
  [ "$CH_STATUS" != not-activated ] && UPDATER_DEP=", clearpath-updater (>= 0.2.2~)"   # the page and README tell people to run `sudo clearpath-update on`, which exists from 0.2.2
  # What this package does about updates, in its own record and README.
  python3 - "$DEST/build-info.json" "$CH_STATUS" "$CH_URL" "$CH_FPR" "$CH_NOTE" <<'PY'
import json, sys
f, status, url, fpr, note = sys.argv[1:]
d = json.load(open(f))
d["update_channel"] = {"status": status, "url": url or None, "key_fingerprint": fpr or None, "note": note,
                       "updated_by": "clearpath-updater (its own channel files; this package adds nothing to /etc/apt)" if status not in ("none", "not-activated") else None}
json.dump(d, open(f, "w"), indent=1)
PY
  if [ "$CH_STATUS" = not-activated ]; then
    cat >> "$STAGE/usr/share/doc/$PKG/README" <<RD

UPDATES ARE NOT ACTIVATED IN THIS PACKAGE. It is an internal release candidate: the production update channel (the
signed ClearPath apt repository) does not exist yet. This package installs and runs, and does not update itself.
The public package will carry the channel; it cannot be built without it.
RD
  fi
fi

# The README's update paragraph is written only now that the channel is known (a candidate
# without a channel must not say it updates from the apt repository).
case "$CH_STATUS" in
  none|not-activated)
    UPD="Updates: NOT ACTIVE in this package. It does not update itself; a newer
ClearPath must be installed by hand. (The public package carries the signed
update channel; it cannot be built without it.)" ;;
  *)
    UPD="Updates: by ClearPath's own updater (the clearpath-updater package, which this
package needs). Automatic updates are OFF until you switch them on:
sudo clearpath-update on (off again: sudo clearpath-update off). Once on, it checks
ClearPath's signed update channel by itself, whatever Ubuntu's update settings are,
and adds nothing to /etc/apt. The Updates page in ClearPath shows what it found;
clearpath-update-status prints the same.
To go back one version and hold it: sudo clearpath-update rollback
(sudo clearpath-update resume lets updates continue)." ;;
esac
if [ "$FLAVOR" = release ]; then  # only the release README has the paragraph
python3 - "$STAGE/usr/share/doc/$PKG/README" "$UPD" <<'PY'
import sys
f, upd = sys.argv[1:]
t = open(f).read()
assert t.count("@@CLEARPATH_UPDATES_PARAGRAPH@@") == 1, "README update placeholder missing"
open(f, "w").write(t.replace("@@CLEARPATH_UPDATES_PARAGRAPH@@", upd))
PY
fi

echo "== permissions: nothing writable by group/other, no setuid/setgid"
find "$STAGE" -type d -exec chmod 0755 {} +
find "$STAGE" -type f -exec chmod 0644 {} +
chmod 0755 "$DEST/clearpath" "$DEST/chrome_crashpad_handler" "$STAGE/usr/bin/$PKG"
find "$DEST" -maxdepth 1 -name '*.so*' -exec chmod 0755 {} +
for script in preinst postinst prerm postrm; do fill $script > "$STAGE/DEBIAN/$script"; chmod 0755 "$STAGE/DEBIAN/$script"; done
echo "/etc/apparmor.d/$PKG" > "$STAGE/DEBIAN/conffiles"
chmod 0644 "$STAGE/DEBIAN/conffiles"
SIZE_KB=$(du -sk --exclude=DEBIAN "$STAGE" | cut -f1)
cat > "$STAGE/DEBIAN/control" <<CTL
Package: $PKG
Version: $VERSION
Architecture: amd64
Maintainer: ClearPath project <noreply@clearpath.invalid>
Installed-Size: $SIZE_KB
Depends: libc6 (>= 2.35), libnss3, libnspr4, libexpat1, libatk1.0-0t64 | libatk1.0-0, libatk-bridge2.0-0t64 | libatk-bridge2.0-0, libcups2t64 | libcups2, libdrm2, libgbm1, libgtk-3-0t64 | libgtk-3-0, libpango-1.0-0, libxcomposite1, libxdamage1, libxfixes3, libxkbcommon0, libxrandr2, libasound2t64 | libasound2, ca-certificates, fonts-liberation, xdg-utils${UPDATER_DEP}
Recommends: apparmor
${OLDPKG:+Provides: $OLDPKG
Replaces: $OLDPKG
Conflicts: $OLDPKG
}Section: web
Priority: optional
CTL
if [ "$CH_STATUS" = none ] || [ "$CH_STATUS" = not-activated ]; then
  DESC_UPDATES="Updates are NOT active in this package (no update channel)."
else
  DESC_UPDATES="Updates come from ClearPath's own updater (clearpath-updater), independent of Ubuntu's update settings; they are off until you run: sudo clearpath-update on."
fi
if [ "$FLAVOR" = release ]; then
  cat >> "$STAGE/DEBIAN/control" <<CTL
Description: ClearPath, a Web3-only browser${MARK:+ ($MARK)}
 $PRODUCT, built on Chromium $CHROMIUM.
 $BUILD_KIND
 Installs to a root-owned directory and ships an AppArmor profile so that
 Chromium's sandbox works on Ubuntu 23.10 and later. $DESC_UPDATES
CTL
else
  cat >> "$STAGE/DEBIAN/control" <<CTL
Description: Web3-only browser ($MARK build)
 $PRODUCT, built on Chromium $CHROMIUM.
 $BUILD_KIND
 Installs to a root-owned directory and ships an AppArmor profile so that
 Chromium's sandbox works on Ubuntu 23.10 and later. Not a release: no
 updater and no release signature. Can be installed next to the other local
 build; the two share nothing.
CTL
fi
chmod 0644 "$STAGE/DEBIAN/control"

BAD=$(find "$STAGE" \( -perm /022 -o -perm /6000 -o -type l \) -print | head -5)
[ -z "$BAD" ] || { echo "refusing to package: writable/setuid/symlink entries:"; echo "$BAD"; exit 1; }

DEB="$OUT/${PKG}_${VERSION}_amd64.deb"
echo "== building $DEB"
# The release is compressed harder (xz -9: 180.4 -> 159.1 MB, ~3.5 min instead of ~15 s);
# unpacking needs ~65 MB of memory. DEV / LOCAL TEST stay fast.
XZ_LEVEL=3; [ "$FLAVOR" = release ] && XZ_LEVEL=9
dpkg-deb --root-owner-group -Zxz -z$XZ_LEVEL --build "$STAGE" "$DEB" >/dev/null
# What users get - the starter index as it is inside the .deb (not the staging copy).
if [ -n "$STARTER_SHA" ]; then
  GOT=$( (dpkg-deb --fsys-tarfile "$DEB" | tar -xOf - "./opt/$PKG/clearpath-index/starter.cpix" | sha256sum | cut -d' ' -f1) || true)
  [ "$GOT" = "$STARTER_SHA" ] || { echo "the .deb does not carry the starter index intact ($GOT)" >&2; rm -f "$DEB"; exit 1; }
  echo "== the .deb carries the starter index intact ($STARTER_ENTRIES entries)"
fi
# The staging folder (~1 GB) is not kept: the .deb and its .sha256 are the product.
case "$STAGE" in "$OUT"/stage-*) rm -rf "$STAGE" ;; esac
sha256sum "$DEB" | tee "$DEB.sha256"
ln -sf "$(basename "$DEB")" "$OUT/$PKG-latest.deb"
echo "$DEB"
