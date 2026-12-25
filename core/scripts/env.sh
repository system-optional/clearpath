# Build environment for the Web3 browser core. Source this file.
#
# WEB3_BRAVE_ROOT is the directory that contains src/ (Chromium) with
# src/brave (brave-core) inside it. It defaults to the checkout of the base
# refresh; a new contributor points it at their own checkout.
#
# WEB3_FLAVOR says which of the two local builds is meant:
#   dev        (default) debug self-checks on;  output folder out/Static
#   localtest  release-style, self-checks off;  output folder out/LocalTest
# The two never share an output folder, a package, or a profile.
export WEB3_CORE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export WEB3_PROJECT_ROOT="$(cd "$WEB3_CORE_ROOT/.." && pwd)"
# The build checkout is the pinned Brave/Chromium version in upstream/brave.json. An earlier checkout can be selected with WEB3_BRAVE_ROOT=<its path>.
: "${WEB3_BRAVE_ROOT:=$WEB3_PROJECT_ROOT/engine}"
export WEB3_BRAVE_ROOT
export WEB3_SRC="$WEB3_BRAVE_ROOT/src"
: "${WEB3_FLAVOR:=dev}"
case "$WEB3_FLAVOR" in
  dev)       WEB3_OUT_NAME=Static ;;
  localtest) WEB3_OUT_NAME=LocalTest ;;
  # The RELEASE build. Brave's "Release" configuration (official:
  # ThinLTO, CFI, no debug self-checks), no test-harness key, its own folder out/Release.
  release)   WEB3_OUT_NAME=Release ;;
  *) echo "WEB3_FLAVOR must be dev, localtest or release (got: $WEB3_FLAVOR)" >&2; return 2 2>/dev/null || exit 2 ;;
esac
export WEB3_FLAVOR WEB3_OUT_NAME
export WEB3_OUT="$WEB3_SRC/out/$WEB3_OUT_NAME"
# Where test and build evidence is written (earlier evidence is never overwritten).
: "${WEB3_EVIDENCE:=$WEB3_PROJECT_ROOT/evidence}"
export WEB3_EVIDENCE
# Brave's package.json (devEngines) names the Node and pnpm versions the build needs
# (Node 26.13.1 up to, not including, 27 for this tag). Set WEB3_NODE_BIN to the bin folder of a
# matching Node; this does not change the machine's default Node.
: "${WEB3_NODE_BIN:=$HOME/.nvm/versions/node/v26.13.1/bin}"
export PATH="$WEB3_NODE_BIN:$PATH"

# ---- test harness locations -------------------------------------------------
export WEB3_TESTS="$WEB3_CORE_ROOT/tests"
# WEB3_RUN may be set to another folder (several test runs at the same time, each with its own
# run folder, display, port and mock ports). Default unchanged.
: "${WEB3_RUN:=$WEB3_TESTS/.run}"
export WEB3_RUN
# Browser under test. Default: the build output of WEB3_FLAVOR. An installed package is tested with
# WEB3_BIN=$WEB3_PKG_EXE (/opt/clearpath-dev/clearpath or /opt/clearpath-localtest/clearpath; see below) and WEB3_SANDBOX=1.
# A WEB3_BIN that an OUTER env.sh derived for another checkout or flavor is derived again (otherwise the
# tests would run the default checkout's browser when an outer script had loaded env.sh before WEB3_BRAVE_ROOT applied). A WEB3_BIN set by hand (e.g. an installed /opt/... browser) is never changed.
if [ -n "${WEB3_BIN_DERIVED:-}" ] && [ "${WEB3_BIN:-}" = "$WEB3_BIN_DERIVED" ] && [ "$WEB3_BIN" != "$WEB3_OUT/brave" ]; then
  unset WEB3_BIN
fi
if [ -z "${WEB3_BIN:-}" ]; then WEB3_BIN=$WEB3_OUT/brave; WEB3_BIN_DERIVED=$WEB3_BIN; export WEB3_BIN_DERIVED; fi
export WEB3_BIN
# A window manager and python-xlib for sending real key presses to the test
# display. Both were unpacked without root; any window
# manager and any python with python-xlib work.
: "${WEB3_WM_ROOT:=$WEB3_PROJECT_ROOT/tools/wm/root}"
: "${WEB3_XLIB_PYTHON:=$WEB3_PROJECT_ROOT/tools/venv/bin/python}"
: "${WEB3_DISPLAY:=:96}"
: "${WEB3_PORT:=9444}"
: "${WEB3_MOCK_BASE_PORT:=18900}"
export WEB3_WM_ROOT WEB3_XLIB_PYTHON WEB3_DISPLAY WEB3_PORT WEB3_MOCK_BASE_PORT

# ---- signed test grants -----------------------------------------------------
# The browser honours test-only switches only for a run that carries a grant signed with this machine's private
# harness key (core/.harness/, never packaged; see scripts/harness-grant.py). A grant is for ONE build, ONE profile
# folder and at most 24 hours.
#   web3_grant <profile dir> [caps] [flavor]      caps: comma list of nosandbox, tls-off
# The flavor defaults to the build under test: taken from WEB3_BIN's path where that names it, else WEB3_FLAVOR.
# Installed packages are recognised under their current name (clearpath-<flavor>) and their earlier name
# (web3-browser-<flavor>: the earlier packages can still be installed for the upgrade tests).
web3_bin_flavor() { case "${1:-$WEB3_BIN}" in *localtest*|*LocalTest*) echo localtest ;; */out/Static/*|*clearpath-dev*|*web3-browser-dev*) echo dev ;; *) echo "$WEB3_FLAVOR" ;; esac; }
web3_grant() { python3 "$WEB3_CORE_ROOT/scripts/harness-grant.py" grant "$1" --caps "${2:-}" --flavor "${3:-$(web3_bin_flavor)}"; }

# ---- installed package names ----------------------------------------------------------------------------------------
# The packages were renamed web3-browser-<flavor> -> clearpath-<flavor>; the executable in the
# install folder went from web3-browser to clearpath. The names of the build WEB3_FLAVOR:
#   WEB3_PKG      clearpath-<flavor>     package; also its launcher /usr/bin/<pkg>, desktop entry <pkg>.desktop,
#                                        window class and default profile folder ~/.config/<pkg>
#   WEB3_PKG_OLD  web3-browser-<flavor>  the earlier name ("the earlier package" of the upgrade tests)
#   WEB3_PKG_DIR  /opt/$WEB3_PKG         install folder
#   WEB3_PKG_EXE  $WEB3_PKG_DIR/clearpath  installed executable (web3-browser when WEB3_PKG is an earlier name)
# Each can be set before this file is loaded. A value is kept only for the flavor it was made for (WEB3_PKG_FLAVOR):
# a script that switches WEB3_FLAVOR and loads this file again gets the other flavor's names.
# Scripts that handle BOTH builds use the functions (they follow WEB3_PKG_PREFIX, never a single-build override):
#   web3_pkg <flavor>  web3_pkg_old <flavor>  web3_exe_of <package> [root]  web3_unpacked_exe <root> [package]
# To point the whole harness at the earlier packages: WEB3_PKG_PREFIX=web3-browser.
: "${WEB3_PKG_PREFIX:=clearpath}"
: "${WEB3_PKG_OLD_PREFIX:=web3-browser}"
export WEB3_PKG_PREFIX WEB3_PKG_OLD_PREFIX
web3_pkg() { echo "$WEB3_PKG_PREFIX-${1:-$WEB3_FLAVOR}"; }
web3_pkg_old() { echo "$WEB3_PKG_OLD_PREFIX-${1:-$WEB3_FLAVOR}"; }
# The executable of a package, installed (root "", the default) or unpacked with dpkg-deb -x under <root>.
web3_exe_of() { case "$1" in "$WEB3_PKG_OLD_PREFIX"-*) echo "${2:-}/opt/$1/web3-browser" ;; *) echo "${2:-}/opt/$1/clearpath" ;; esac; }
# The first browser executable found under <root>/opt (any package, or the given one), current names first.
web3_unpacked_exe() {
  local r=$1 e
  if [ -n "${2:-}" ]; then set -- "$(web3_exe_of "$2" "$r")"
  else set -- "$r"/opt/"$WEB3_PKG_PREFIX"-*/clearpath "$r"/opt/"$WEB3_PKG_PREFIX"-*/web3-browser "$r"/opt/"$WEB3_PKG_OLD_PREFIX"-*/web3-browser; fi
  for e in "$@"; do [ -x "$e" ] && { echo "$e"; return 0; }; done
  return 1
}
if [ "${WEB3_PKG_FLAVOR:-$WEB3_FLAVOR}" != "$WEB3_FLAVOR" ]; then unset WEB3_PKG WEB3_PKG_OLD WEB3_PKG_DIR WEB3_PKG_EXE; fi
: "${WEB3_PKG:=$(web3_pkg)}"
: "${WEB3_PKG_OLD:=$(web3_pkg_old)}"
: "${WEB3_PKG_DIR:=/opt/$WEB3_PKG}"
: "${WEB3_PKG_EXE:=$WEB3_PKG_DIR/$(basename "$(web3_exe_of "$WEB3_PKG")")}"
WEB3_PKG_FLAVOR=$WEB3_FLAVOR
export WEB3_PKG WEB3_PKG_OLD WEB3_PKG_DIR WEB3_PKG_EXE WEB3_PKG_FLAVOR

# ---- process clean-up stays inside this machine's own processes ----------------------------------------------------
# On the host, pkill / pgrep also see processes INSIDE containers (one kernel): a host test run's
# clean-up ("pkill -f mock/mock-servers.mjs", "--user-data-dir=...") would also match processes of other test environments. Every
# script that loads this file uses these instead: only processes in the caller's own PID namespace.
pkill() { command pkill --ns $$ --nslist pid "$@"; }
pgrep() { command pgrep --ns $$ --nslist pid "$@"; }
