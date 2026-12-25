# ClearPath macOS — environment shared by msetup.sh and mbuild.sh (sourced; bash 3.2). RUNS ON THE MAC.
# Every download cache the build tools would otherwise put in the home folder (~/Library/pnpm, ~/Library/Caches/pnpm,
# ~/.npm, vpython, CIPD, Python bytecode) is kept inside ~/ClearPath-build.noindex/cache, so deleting the build folder
# removes everything the build added.
SRC="${CP_ENGINE_SRC:-$M/engine/src}"; DT="$SRC/brave/vendor/depot_tools"; C="$M/cache"
mkdir -p "$C"
# The pinned Brave version needs the Node range in its package.json devEngines (26.13.1 or newer); CP_NODE_BIN when set, else the 26.13.1
# install (official tarball, SHA-256 checked). tools/node (24.22) is kept.
export PATH="${CP_NODE_BIN:-$M/tools/node-v26.13.1/bin}:$DT:$DT/python-bin:$PATH"
export DEPOT_TOOLS_UPDATE=0 DEPOT_TOOLS_METRICS=0 GCLIENT_SUPPRESS_GIT_VERSION_WARNING=1
export npm_config_store_dir="$C/pnpm-store" pnpm_config_store_dir="$C/pnpm-store"
export npm_config_cache_dir="$C/pnpm-cache" pnpm_config_cache_dir="$C/pnpm-cache"
export npm_config_state_dir="$C/pnpm-state" pnpm_config_state_dir="$C/pnpm-state"
export npm_config_cache="$C/npm" XDG_CACHE_HOME="$C/xdg" XDG_DATA_HOME="$C/xdg-data" XDG_STATE_HOME="$C/xdg-state"
export VPYTHON_VIRTUALENV_ROOT="$C/vpython-root" CIPD_CACHE_DIR="$C/cipd" PYTHONPYCACHEPREFIX="$C/pycache"
export CARGO_HOME="$C/cargo"
# 256 open files (macOS default) is too few for the patch/build tools; the hard limit allows more (no admin needed)
ulimit -n 10240 2>/dev/null || true
