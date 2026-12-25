#!/bin/bash
# ClearPath macOS — one-time setup of the build folder. RUNS ON THE MAC (bash 3.2 compatible).
#   tools/msetup.sh check   environment report; says exactly which setup step is still missing (never performs it)
#   tools/msetup.sh node    Node 24.22.1 (official nodejs.org build, checksum-verified) + pnpm 11 into tools/node
#   tools/msetup.sh sync    Brave's own sync for target_os mac: Mac-only Chromium dependencies, toolchains, patches
# Everything stays in ~/ClearPath-build.noindex. No account sign-in, no licence acceptance, nothing system-wide.
set -u
M="$(cd "$(dirname "$0")/.." && pwd)"
. "$M/tools/menv.sh"   # SRC, PATH, and every cache inside the build folder
[ "$(uname -s)" = Darwin ] || { echo "msetup.sh runs on the Mac" >&2; exit 3; }
case "${1:?check|node|sync}" in
check)
  echo "macOS $(sw_vers -productVersion) ($(sw_vers -buildVersion)) $(uname -m); memory $(( $(sysctl -n hw.memsize) / 1073741824 )) GB"
  df -g / | awk 'NR==2{print "disk free " $4 " GiB"}'
  OK=1
  # The pinned Chromium version is built with the macOS 27 SDK (Xcode 27); Xcode 27 needs macOS 26.6 or later.
  if [ "$(sw_vers -productVersion | cut -d. -f1)" -lt 26 ]; then
    echo "ACTION NEEDED: System Settings > General > Software Update: upgrade to macOS 27 (free); Xcode 27 does not run on $(sw_vers -productVersion)"; OK=0
  fi
  # Apple's developer tools: the standalone Command Line Tools (installed with `xcode-select --install`, no Apple
  # Account) or full Xcode. ClearPath's Chromium patches (build-mac-find_sdk.py, build-config-apple-sdk_info.py)
  # accept both.
  D=$(xcode-select -p 2>/dev/null) || D=""
  case "$D" in
    /Library/Developer/CommandLineTools) echo "developer dir: $D (Command Line Tools $(pkgutil --pkg-info=com.apple.pkg.CLTools_Executables 2>/dev/null | awk '/^version:/{print $2}'))" ;;
    */Xcode*.app/Contents/Developer)
      echo "developer dir: $D"
      if V=$(xcodebuild -version 2>&1); then echo "$V" | tr '\n' ' '; echo
      else echo "ACTION NEEDED: open Xcode once and agree to Apple's licence"; echo "  $V" | head -2; OK=0; fi ;;
    *) echo "ACTION NEEDED: in Terminal run  xcode-select --install  then click Install and Agree (Apple's free Command Line Tools)"
       echo "  (developer dir now: ${D:-none})"; OK=0 ;;
  esac
  if [ $OK = 1 ]; then
    if P=$(xcrun --sdk macosx --show-sdk-path 2>&1); then echo "macOS SDK $(xcrun --sdk macosx --show-sdk-version) at $P"
    else echo "no macOS SDK: $P"; OK=0; fi
    # The pinned Chromium version calls macOS 26 and 27 APIs: the SDK must be 27 or newer
    [ "$(xcrun --sdk macosx --show-sdk-version 2>/dev/null | cut -d. -f1)" -ge 27 ] 2>/dev/null || { echo "macOS SDK older than 27: update the Command Line Tools (Software Update)"; OK=0; }
    printf 'clang   %s\n' "$(xcrun -f clang 2>/dev/null || echo MISSING)"
    for t in libtool lipo strip install_name_tool codesign_allocate; do xcrun -f $t >/dev/null 2>&1 || { echo "MISSING $t"; OK=0; }; done
    xcrun -f actool >/dev/null 2>&1 && echo "actool  present (icon catalog)" || echo "actool  absent: icon from app.icns (expected with Command Line Tools)"
    xcrun metal --version >/dev/null 2>&1 && echo "metal   present (ANGLE shaders prebuilt)" || echo "metal   absent: ANGLE compiles its shaders at run time (expected with Command Line Tools)"
  fi
  [ -x "$M/tools/node/bin/node" ] && echo "node $("$M/tools/node/bin/node" -v), pnpm $("$M/tools/node/bin/pnpm" -v 2>/dev/null)" || echo "node: not set up (msetup.sh node)"
  [ -d "$SRC/.git" ] && echo "chromium $(cat "$SRC/chrome/VERSION" | tr '\n' ' ')" || echo "chromium source: missing"
  # git is part of Xcode: calling it before Xcode exists opens Apple's "install developer tools" window on the Mac
  if [ $OK = 1 ] && [ -d "$SRC/brave/.git" ]; then echo "brave $(git -C "$SRC/brave" log -1 --format='%h %s')"
  else [ -d "$SRC/brave/.git" ] && echo "brave source: present" || echo "brave source: missing"; fi
  [ $OK = 1 ] && echo "RESULT ready" || echo "RESULT action needed"
  ;;
node)
  T="$M/downloads/node-v24.22.1-darwin-arm64.tar.gz"
  ( cd "$M/downloads" && grep ' node-v24.22.1-darwin-arm64.tar.gz$' SHASUMS256.txt | shasum -a 256 -c - ) || exit 3
  rm -rf "$M/tools/node.tmp"; mkdir -p "$M/tools/node.tmp"
  tar -xzf "$T" -C "$M/tools/node.tmp" --strip-components 1 && rm -rf "$M/tools/node" && mv "$M/tools/node.tmp" "$M/tools/node"
  npm install -g --prefix "$M/tools/node" pnpm@11 >/dev/null && echo "node $(node -v), pnpm $(pnpm -v)"
  ;;
sync)
  "$0" check | grep -q '^RESULT ready' || { echo "developer tools not ready: run tools/msetup.sh check" >&2; exit 3; }
  [ -x "$M/tools/node/bin/pnpm" ] || { echo "run tools/msetup.sh node first" >&2; exit 3; }
  # --lean_sync: Chromium is already at the pinned tag (copied from the Linux build machine) -> Brave resets src to that local tag
  #   instead of `gclient sync --revision src@refs/tags/…`, which on this shallow copy fetched all of Chromium's
  #   history.
  # --no-history: dependencies that are new for mac are cloned shallow.
  # pre-flight: the copied Chromium must already be at the tag Brave pins; otherwise a sync would have to download it
  WANT=$(node -p "require('$SRC/brave/package.json').config.projects.chrome.tag" 2>/dev/null)
  HAVE=$(git -C "$SRC" describe --tags --exact-match HEAD 2>/dev/null)
  [ -n "$WANT" ] && [ "$WANT" = "$HAVE" ] || { echo "REFUSED: Chromium is at '${HAVE:-unknown}', Brave pins '${WANT:-unknown}'" >&2; exit 3; }
  echo "pre-flight: Chromium $HAVE = Brave's pinned tag; lean sync (no Chromium download)"
  cd "$SRC/brave" && pnpm run sync --target_os=mac --target_arch=arm64 --lean_sync --no-history
  ;;
*) echo "usage: msetup.sh check|node|sync" >&2; exit 2 ;;
esac
