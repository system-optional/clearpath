#!/usr/bin/env bash
# Prints the Brave-style version that ClearPath Windows writes into chrome/VERSION (MINOR.BUILD.PATCH).
# Windows sees the build as <Chromium major>.<that version>: PATCH = Brave patch number x 100 + the ClearPath Windows candidate number
# (config/WIN_CANDIDATE, 1-99). Every new candidate must be higher than the one before, so Windows' installer treats
# it as an update and refuses to put an older one over it (otherwise every build would have
# the same version with candidate 0). A new Brave patch release is higher again; restart the candidate number at 1.
set -eu
W="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BV=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["version"])' "${WIN_ENGINE:-$W/engine158}/src/brave/package.json")  # WIN_ENGINE: see wbuild.sh
C=$(tr -d ' \n' < "$W/config/WIN_CANDIDATE")
[[ "$C" =~ ^[0-9]+$ ]] && (( C >= 1 && C <= 99 )) || { echo "config/WIN_CANDIDATE must be 1-99" >&2; exit 2; }
IFS=. read -r MA MI PA <<< "$BV"
(( PA * 100 + C <= 65535 )) || { echo "patch number too large for a Windows version" >&2; exit 2; }
echo "$MA.$MI.$(( PA * 100 + C ))"
