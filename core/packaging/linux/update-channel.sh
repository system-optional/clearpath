#!/usr/bin/env bash
# Which signed update channel a ClearPath RELEASE package carries, checked.
#   update-channel.sh <public|candidate>      prints shell assignments (CH_STATUS CH_URL CH_KEYRING CH_FPR CH_HOST
#                                             CH_NOTE); exit 3 when a PUBLIC build has no verified production channel
# Where the channel comes from:
#   1. production: core/release/update-channel.json (WEB3_UPDATE_CHANNEL_FILE for tests of this script), written by
#      the publisher once the repository and key exist. Status
#      "activated": an https address, the public keyring kept beside it, its SHA-256 and its one key's fingerprint.
#      Every one of these is checked here again; the DEVELOPMENT key is never accepted.
#   2. lab / test: WEB3_APT_URL + WEB3_APT_KEYRING (the isolated test repository; file: addresses allowed). Refused for
#      a PUBLIC build: a published package never carries a test channel.
#   3. none: status "not-activated" (an internal candidate only). A PUBLIC build without (1) is refused (exit 3), so
#      the public installer always has the verified configuration.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CORE="$(cd "$HERE/../.." && pwd)"
KIND=${1:?usage: update-channel.sh public|candidate}
CHFILE=${WEB3_UPDATE_CHANNEL_FILE:-$CORE/release/update-channel.json}
DEVFPR=$(cat "$HERE/repo/keys/clearpath-archive-DEVELOPMENT.fingerprint")
die() { echo "update channel: $*" >&2; exit 3; }
keyinfo() { # <keyring> -> "<number of public keys> <fingerprint of the first> <secret material?>"
  local t; t=$(mktemp -d); trap 'rm -rf "$t"' RETURN
  local out; out=$(GNUPGHOME="$t" gpg --batch --with-colons --show-keys "$1" 2>/dev/null) || { echo "0 - 0"; return; }
  echo "$(grep -c '^pub' <<<"$out") $(awk -F: '/^fpr/{print $10; exit}' <<<"$out") $(grep -c '^sec' <<<"$out")"
}
host_of() { # https://host[:port]/path -> host ; file:... -> "" (apt's origin of a local archive)
  case "$1" in https://*|http://*) local h=${1#*://}; h=${h%%/*}; echo "${h%%:*}" ;; *) echo "" ;; esac
}
emit() { printf 'CH_STATUS=%q\nCH_URL=%q\nCH_KEYRING=%q\nCH_FPR=%q\nCH_HOST=%q\nCH_NOTE=%q\n' "$@"; }

if [ -n "${WEB3_APT_URL:-}" ]; then
  [ "$KIND" = public ] && die "a public build never carries a lab/test channel (WEB3_APT_URL is set)"
  KR=${WEB3_APT_KEYRING:?WEB3_APT_KEYRING is needed with WEB3_APT_URL}
  read -r N FPR SEC < <(keyinfo "$KR")
  [ "$SEC" = 0 ] || die "the keyring holds secret key material: $KR"
  [ "$N" = 1 ] || die "the keyring must hold exactly one public key: $KR ($N)"
  ST=test; NOTE="isolated TEST channel ($WEB3_APT_URL), signed with the DEVELOPMENT key: for the test VM only"
  [ "$FPR" != "$DEVFPR" ] && { ST=lab; NOTE="lab channel ($WEB3_APT_URL), key $FPR: not the production channel"; }
  emit "$ST" "$WEB3_APT_URL" "$(readlink -f "$KR")" "$FPR" "$(host_of "$WEB3_APT_URL")" "$NOTE"
  exit 0
fi

STATUS=not-activated
[ -f "$CHFILE" ] && STATUS=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("status",""))' "$CHFILE")
if [ "$STATUS" != activated ]; then
  [ "$KIND" = public ] && die "the production update channel is not activated ($CHFILE: $STATUS). A public package must update itself: the publisher activates it once the repository and key exist"
  emit not-activated "" "" "" "" "the production update channel is not activated yet (no real repository or key exists): this package installs and runs, and does not update itself"
  exit 0
fi
read -r URL KREL SHA FPRW < <(python3 -c 'import json,sys; c=json.load(open(sys.argv[1])); print(c["url"], c["keyring"], c["keyring_sha256"], c["fingerprint"])' "$CHFILE")
KR="$CORE/../$KREL"; [ -f "$KR" ] || KR="$CORE/$KREL"
[ -f "$KR" ] || die "the activated channel's keyring is missing: $KREL"
case "$URL" in https://?*) ;; *) die "the production address must be https: $URL" ;; esac
[ "$(sha256sum "$KR" | cut -d' ' -f1)" = "$SHA" ] || die "the keyring changed since activation (SHA-256): $KR"
read -r N FPR SEC < <(keyinfo "$KR")
[ "$N" = 1 ] && [ "$SEC" = 0 ] || die "the production keyring must hold exactly one public key and nothing secret"
[ "$FPR" = "$FPRW" ] || die "the keyring's key $FPR is not the activated one $FPRW"
[ "$FPR" != "$DEVFPR" ] || die "the DEVELOPMENT key is never a production key"
emit production "$URL" "$(readlink -f "$KR")" "$FPR" "$(host_of "$URL")" "production channel $URL, key $FPR"
