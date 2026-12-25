#!/usr/bin/env python3
"""ClearPath's one licence file, LICENSE.txt, for every package.

The Windows installer and the macOS package ship the same licence / copyright text as the Linux .deb
(/usr/share/doc/clearpath/copyright): the brave-core notice, the full MPL-2.0 text, the Chromium BSD text and the one
"Source:" line. This script is the one source of that text, so the copies cannot drift. Each platform runs it on its own
engine tree at the same commit and gets the same bytes (no dates, versions or paths of the machine go in).

Inputs (all inside the engine source tree <src>):
  brave/script/clearpath_credits/brave_core_NOTICE.txt   the brave-core notice (browser patch 0045)
  brave/script/clearpath_credits/clearpath_source_line.txt  the single "Source: ..." constant (patch 0045)
  brave/LICENSE   the full Mozilla Public License 2.0
  LICENSE         Chromium's BSD-3-Clause licence

Usage: make-license.py <engine src dir> <out file>      (out file is replaced atomically)
       make-license.py <engine src dir> --check <file>  (exit 0 only when <file> is exactly what this tree gives)
Exit 0 = written / matches; 3 = patch 0045's two inputs are both absent (nothing written: the build predates 0045);
     4 = refused (an input is missing, not a plain file, not UTF-8 or not what it should be; reason printed);
     5 = --check: the file differs; 2 = usage.
"""
import os, sys

NOTICE = "brave/script/clearpath_credits/brave_core_NOTICE.txt"
SOURCE = "brave/script/clearpath_credits/clearpath_source_line.txt"
MPL = "brave/LICENSE"
BSD = "LICENSE"
RULE = "=" * 78

HEAD = """ClearPath, a web browser.
Copyright (c) 2026 System: Optional (project-specific code, MPL-2.0).

ClearPath is built on Chromium (BSD-3-Clause and others, https://www.chromium.org)
and on the browser core named in the notice below (MPL-2.0). Project-specific code
is under MPL-2.0. Every third-party licence is listed in the browser at
clearpath://credits (the same page as chrome://credits). The full texts of the two
main licences follow at the end of this file.
"""

DATA = """Protection rules (clearpath-rules/clearpath-rules.cprs, installed with the
browser) are built from public lists, with the rules this engine cannot use or
ClearPath does not allow (page rewriting) left out
(clearpath-rules/BUILD_REPORT.json):
  EasyList and EasyPrivacy, (c) The EasyList authors (https://easylist.to/),
    dual-licensed GPL-3.0-or-later / CC BY-SA 3.0-or-later. The lists as used
    here are available under the same terms.
  polkadot-js/phishing (https://github.com/polkadot-js/phishing), Apache-2.0
    (full text: https://www.apache.org/licenses/LICENSE-2.0.txt).
  Phishing.Database (https://github.com/Phishing-Database/Phishing.Database),
    MIT, (c) 2018-2025 Mitchell Krog, Nissar Chababy.
  urlhaus-filter (https://gitlab.com/malware-filter/urlhaus-filter), MIT /
    CC0-1.0; data from URLhaus (abuse.ch), CC0-1.0.
  ScamSniffer scam-database (https://github.com/scamsniffer/scam-database),
    GPL-3.0 (full text: https://www.gnu.org/licenses/gpl-3.0.txt). The list as
    used here is available under the same terms at that address.

Downloaded while the browser runs (automatic updates; nothing of them is in
this package): the lists above from their projects, MetaMask
eth-phishing-detect (https://github.com/MetaMask/eth-phishing-detect, DBAD
Public License 1.2, (c) 2018 kumavis), and Chromium's certificate data
(revocation list, Chrome Root Store, key pins) from Google's update server,
under Google's terms for that data.
"""


def refuse(msg):
    print(f"make-license: REFUSED: {msg}", flush=True)
    sys.exit(4)


def read(src, rel, must):
    p = os.path.join(src, rel)
    if os.path.islink(p) or not os.path.isfile(p):
        refuse(f"{rel} is missing or not a plain file")
    try:
        with open(p, "rb") as f:
            raw = f.read(1 << 20)
        t = raw.decode("utf-8")
    except (OSError, UnicodeDecodeError) as e:
        refuse(f"cannot read {rel} as UTF-8 text: {type(e).__name__}: {e}")
    if len(raw) >= 1 << 20:
        refuse(f"{rel} is too large for a licence text")
    t = t.replace("\r\n", "\n").lstrip("﻿")
    if must not in t:
        refuse(f"{rel} does not contain {must!r}")
    return t.rstrip("\n") + "\n"


def build(src):
    have = [os.path.lexists(os.path.join(src, r)) for r in (NOTICE, SOURCE)]
    if not any(have):
        print("make-license: patch 0045's credits files are not in this tree: no LICENSE.txt (the build predates 0045)",
              flush=True)
        sys.exit(3)
    notice = read(src, NOTICE, "Mozilla Public License")
    source = read(src, SOURCE, "Source:").strip()
    if "\n" in source or not source.startswith("Source: "):
        refuse(f"{SOURCE} is not one line starting with 'Source: '")
    mpl = read(src, MPL, "Mozilla Public License Version 2.0")
    bsd = read(src, BSD, "The Chromium Authors")
    # the notice ends "The complete text of the MPL follows below that line": the MPL comes right after the Source line
    text = (HEAD + "\n" + DATA + "\n" + RULE + "\n" + notice + "\n" + source + "\n" +
            RULE + "\nMozilla Public License 2.0 (the browser core and the project-specific code)\n" + RULE + "\n\n" +
            mpl + "\n" + RULE + "\nChromium: BSD-3-Clause (the licence of the Chromium code itself; the licences of\n"
            "the third-party code it contains are on the credits page named above)\n" + RULE + "\n\n" + bsd)
    # the word may appear only in the notice the MPL needs
    outside = text.replace(notice, "").lower()
    if "brave" in outside:
        refuse("the word 'brave' appears outside the brave-core notice")
    return text.encode("utf-8")


def main(argv):
    if len(argv) == 2 and not argv[1].startswith("--"):
        src, out = argv
        data = build(src)
        import tempfile
        # a unique temp name (mkstemp: O_EXCL, never an existing file or link), so a leftover from a killed run can never
        # block packaging
        try:
            fd, tmp = tempfile.mkstemp(prefix=os.path.basename(out) + ".", suffix=".make-license-new",
                                       dir=os.path.dirname(os.path.abspath(out)))
        except OSError as e:
            refuse(f"cannot create a temp file beside {out}: {e}")
        try:
            with os.fdopen(fd, "wb") as f:
                f.write(data)
            os.chmod(tmp, 0o644)
            os.replace(tmp, out)
        except BaseException:
            try:
                os.unlink(tmp)
            except OSError:
                pass
            raise
        import hashlib
        print(f"make-license: wrote {out} ({len(data)} bytes, sha256 {hashlib.sha256(data).hexdigest()})", flush=True)
        return 0
    if len(argv) == 3 and argv[1] == "--check":
        src, _, f = argv
        data = build(src)
        try:
            got = open(f, "rb").read()
        except OSError as e:
            print(f"make-license: CHECK FAIL: cannot read {f}: {e}", flush=True)
            return 5
        if got != data:
            print(f"make-license: CHECK FAIL: {f} is not this tree's LICENSE.txt", flush=True)
            return 5
        print(f"make-license: CHECK PASS: {f} is this tree's LICENSE.txt", flush=True)
        return 0
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
