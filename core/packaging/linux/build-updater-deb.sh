#!/usr/bin/env bash
# Builds clearpath-updater_<version>_all.deb: ClearPath's own Linux updater, independent of Ubuntu's
# update settings. No Chromium build involved; it works with any installed ClearPath RELEASE package (also one built
# before the channel existed). Automatic updates are OFF by
# default: a fresh install contacts nobody until the person runs  sudo clearpath-update on  (off: sudo clearpath-update off);
# an upgrade keeps the person's choice.
#   build-updater-deb.sh <public|candidate> <out dir>
# The channel comes from update-channel.sh (the same rules as the browser package): public = the ACTIVATED production
# channel only (https, the production key, never the development key); candidate = may carry a lab/TEST channel
# (WEB3_APT_URL + WEB3_APT_KEYRING) and says so in its name, description and channel.json.
# Contents (root:root, nothing setuid):
#   /usr/lib/clearpath-updater/clearpath-update        the updater (run only by the service, as root)
#   /usr/bin/clearpath-update-status                   prints the updater's last result (any user)
#   /usr/share/clearpath-updater/clearpath.sources     ClearPath's channel, Signed-By its one key (NOT in /etc/apt:
#   /usr/share/clearpath-updater/clearpath-archive.gpg  the system's apt and Ubuntu's updaters never see it)
#   /usr/share/clearpath-updater/channel.json          what the channel is
#   /lib/systemd/system/clearpath-update.{service,timer}
#   /lib/systemd/system/clearpath-update-request.{path,service}  "Check now" on the Updates page (starts
#                                                      only the existing check; /usr/lib/tmpfiles.d/clearpath-updater.conf
#                                                      makes /run/clearpath-updater; request/ is its own 64 KiB tmpfs,
#                                                      run-clearpath\x2dupdater-request.mount, mode 1733)
#   /etc/default/clearpath-update                       AUTO_UPDATE=yes|no, MAX_DEFER_HOURS (conffile)
set -euo pipefail
umask 022
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KIND=${1:?public|candidate}; OUT=${2:?out dir}; mkdir -p "$OUT"
CH_OUT=$("$HERE/update-channel.sh" "$KIND") || { echo "refusing to build: no verified update channel (update-channel.sh)" >&2; exit 1; }
eval "$CH_OUT"
case "$CH_STATUS" in production|test|lab) ;; *) echo "refusing to build: the updater needs a channel (status $CH_STATUS: $CH_NOTE)" >&2; exit 1 ;; esac
[ "$KIND" = public ] && [ "$CH_STATUS" != production ] && { echo "refusing: a public updater carries only the production channel" >&2; exit 1; }
VER=${WEB3_UPDATER_VERSION:-0.2.4}; [ "$CH_STATUS" = production ] || VER="$VER~$CH_STATUS$(date -u +%Y%m%d%H%M)"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; S="$T/pkg"
install -d -m 0755 "$S/DEBIAN" "$S/usr/lib/clearpath-updater" "$S/usr/bin" "$S/usr/share/clearpath-updater" \
  "$S/lib/systemd/system" "$S/etc/default" "$S/usr/share/doc/clearpath-updater" "$S/usr/lib/tmpfiles.d"
install -m 0755 "$HERE/updater/clearpath-update" "$S/usr/lib/clearpath-updater/clearpath-update"
install -d -m 0755 "$S/usr/sbin"; ln -s ../lib/clearpath-updater/clearpath-update "$S/usr/sbin/clearpath-update"
install -m 0644 "$HERE/updater/clearpath-update.service" "$HERE/updater/clearpath-update.timer" "$S/lib/systemd/system/"
install -m 0644 "$HERE/updater/clearpath-update-request.path" "$HERE/updater/clearpath-update-request.service" "$S/lib/systemd/system/"
install -m 0644 "$HERE/updater/run-clearpath\x2dupdater-request.mount" "$S/lib/systemd/system/run-clearpath\x2dupdater-request.mount"
install -m 0644 "$HERE/updater/clearpath-updater.tmpfiles" "$S/usr/lib/tmpfiles.d/clearpath-updater.conf"
install -m 0644 "$HERE/updater/default" "$S/etc/default/clearpath-update"
install -m 0644 "$CH_KEYRING" "$S/usr/share/clearpath-updater/clearpath-archive.gpg"
install -m 0644 "$HERE/updater/apt.conf" "$S/usr/share/clearpath-updater/apt.conf"
install -d -m 0755 "$S/usr/share/clearpath-updater/empty.d"
printf 'Types: deb\nURIs: %s\nSuites: stable\nComponents: main\nSigned-By: /usr/share/clearpath-updater/clearpath-archive.gpg\n' "$CH_URL" \
  > "$S/usr/share/clearpath-updater/clearpath.sources"
python3 - "$S/usr/share/clearpath-updater/channel.json" "$CH_STATUS" "$CH_URL" "$CH_FPR" "$CH_NOTE" "$VER" <<'PY'
import json, sys
f, st, url, fpr, note, ver = sys.argv[1:]
json.dump({"updater_version": ver, "channel": st, "url": url, "key_fingerprint": fpr, "note": note}, open(f, "w"), indent=1)
PY
cat > "$S/usr/bin/clearpath-update-status" <<'EOF'
#!/bin/sh
# What ClearPath's updater did last (read-only).
echo "ClearPath updater: timer $(systemctl is-enabled clearpath-update.timer 2>/dev/null)/$(systemctl is-active clearpath-update.timer 2>/dev/null), next run $(systemctl show -p NextElapseUSecRealtime --value clearpath-update.timer 2>/dev/null)"
grep -h '^AUTO_UPDATE=' /etc/default/clearpath-update 2>/dev/null
python3 -c "import json;c=json.load(open('/usr/share/clearpath-updater/channel.json'));print('channel:',c['channel'],c['url'],'key',c['key_fingerprint'])" 2>/dev/null
cat /var/lib/clearpath-updater/status 2>/dev/null || echo "no run yet"
[ -r /run/clearpath-updater/last-request ] && { echo "last Check now request:"; cat /run/clearpath-updater/last-request; }
EOF
chmod 0755 "$S/usr/bin/clearpath-update-status"
cat > "$S/usr/share/doc/clearpath-updater/README" <<EOF
ClearPath updater $VER ($CH_STATUS channel: $CH_URL, key $CH_FPR)
Automatic updates are OFF until you switch them on. A fresh install of this package contacts nobody and downloads nothing.
Switch on:  sudo clearpath-update on   (it then checks hourly and after start-up, and starts one check at once).
Switch off: sudo clearpath-update off  (an upgrade of this package keeps your choice, on or off).
Once on, it installs verified ClearPath updates by itself, independent of Ubuntu's update settings. Only the clearpath
package is ever installed or changed. If that channel cannot be reached or reports a server error, the same signed files
are looked for on Arweave, at ClearPath's own site clearpath.sns. The servers asked for the name (up to three, Solana RPC)
and for the files (Arweave gateways) then see your Internet address. They get the same checks. AUTO_UPDATE=no in /etc/default/clearpath-update also stops every check.
Go back one version and pause: sudo clearpath-update rollback (then: sudo clearpath-update resume).
"Check now" on ClearPath's Updates page asks for the same check at once (at most once a minute; only while updates are on).
Last result: clearpath-update-status
EOF
echo "/etc/default/clearpath-update" > "$S/DEBIAN/conffiles"
DESC="ClearPath's own updater (verified ClearPath updates only)"
[ "$CH_STATUS" = production ] || DESC="$DESC - ${CH_STATUS^^} CHANNEL, not for public use"
cat > "$S/DEBIAN/control" <<EOF
Package: clearpath-updater
Version: $VER
Architecture: all
Maintainer: ClearPath project <noreply@clearpath.invalid>
Depends: clearpath, apt (>= 2.0), systemd, gpgv | sqv
Section: web
Priority: optional
Description: $DESC
 Off until you switch it on (sudo clearpath-update on). Once on, it checks ClearPath's signed channel hourly
 and after start-up and installs newer verified ClearPath versions by itself. Uses its own sources, keyring and package lists; never changes other packages or
 Ubuntu's update settings. Channel: $CH_URL (key $CH_FPR). $CH_NOTE
EOF
cat > "$S/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = configure ] && [ -d /run/systemd/system ]; then
  systemctl daemon-reload >/dev/null 2>&1 || true
  # A first install is OFF. Nothing is enabled and nobody is contacted until the person
  # runs "sudo clearpath-update on". An upgrade or reinstall keeps the person's choice (a timer they enabled stays enabled,
  # one they disabled stays disabled).
  # after "apt remove" (prerm left a marker) a reinstall is a fresh install again: off
  systemd-tmpfiles --create /usr/lib/tmpfiles.d/clearpath-updater.conf >/dev/null 2>&1 || true
  # (dpkg gives no old version when it repairs a half-installed package: that is NOT a fresh install while the timer is
  # enabled, so the person's ON choice is kept then)
  if [ -e /var/lib/clearpath-updater/removed ] || { [ -z "$2" ] && ! systemctl is-enabled clearpath-update.timer >/dev/null 2>&1; }; then rm -f /var/lib/clearpath-updater/removed
    # off: the updater's own switch disables the timer and the request watcher and writes the status (state=disabled)
    /usr/lib/clearpath-updater/clearpath-update off >/dev/null 2>&1 || true
    systemctl disable --now clearpath-update.timer clearpath-update-request.path >/dev/null 2>&1 || true
  elif systemctl is-enabled clearpath-update.timer >/dev/null 2>&1; then systemctl restart clearpath-update.timer >/dev/null 2>&1 || true; fi
  # the Updates page's "Check now" watcher follows the timer (the person's choice): on with it, never alone
  if systemctl is-enabled clearpath-update.timer >/dev/null 2>&1; then systemctl enable --now clearpath-update-request.path >/dev/null 2>&1 || true
  else systemctl disable --now clearpath-update-request.path >/dev/null 2>&1 || true; fi
fi
exit 0
EOF
cat > "$S/DEBIAN/prerm" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = remove ]; then mkdir -p /var/lib/clearpath-updater && touch /var/lib/clearpath-updater/removed
  [ -d /run/systemd/system ] && systemctl disable --now clearpath-update.timer clearpath-update-request.path >/dev/null 2>&1 || true
  [ -d /run/systemd/system ] && systemctl stop 'run-clearpath\x2dupdater-request.mount' >/dev/null 2>&1 || true
  rm -rf /run/clearpath-updater; fi
exit 0
EOF
cat > "$S/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
[ -d /run/systemd/system ] && systemctl daemon-reload >/dev/null 2>&1 || true
[ "$1" = purge ] && rm -rf /var/lib/clearpath-updater
exit 0
EOF
chmod 0755 "$S/DEBIAN/postinst" "$S/DEBIAN/prerm" "$S/DEBIAN/postrm"
DEB="$OUT/clearpath-updater_${VER}_all.deb"
dpkg-deb --root-owner-group -Zxz --build "$S" "$DEB" >/dev/null
sha256sum "$DEB" | tee "$DEB.sha256"
