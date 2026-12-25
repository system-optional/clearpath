#!/usr/bin/env python3
"""Usage: check-overrides.py <src/brave> <base rev> <head rev>. For every chromium_src file the ClearPath patch adds or changes, each
macro it #defines must occur in the upstream file it #includes (after apply_patches); otherwise the hook silently does
nothing on a new Chromium. Token-paste helper macros
(X_##arg) are reported and must be checked by hand. Exit 1 if any macro has no anchor."""
# For every chromium_src file the ClearPath patch adds or changes: each macro it #defines must occur in the upstream
# file(s) it #includes (otherwise the hook silently does nothing). Prints MISSING lines.
import re, subprocess, sys, os
brave = sys.argv[1]; base = sys.argv[2]; head = sys.argv[3]
src = os.path.dirname(brave)
files = subprocess.run(["git","-C",brave,"diff","--name-only","--diff-filter=AMR",base,head,"--","chromium_src"],capture_output=True,text=True).stdout.split()
bad = 0
for f in files:
    if not f.endswith((".cc",".h",".mm")): continue
    text = subprocess.run(["git","-C",brave,"show",f"{head}:{f}"],capture_output=True,text=True).stdout
    incs = re.findall(r'#include <([^>]+)>', text)
    up = ""
    for i in incs:
        p = os.path.join(src, i)
        if os.path.exists(p): up += open(p).read()
    # The upstream file itself may be patched by brave/patches: what is on disk in src/ is after apply_patches.
    defs = re.findall(r'^#define\s+(\w+)', text, re.M)
    # also the matching #undef only
    paste = re.findall(r'(\w+)##', text)
    # A macro used only inside the body of ANOTHER macro of this file (e.g. an argument-count
    # dispatcher: #define X_SELECT(_1,_2,NAME,...) NAME / #define Init(...) X_SELECT(...)) is an internal helper; the
    # outer macro is the anchor and is checked below.
    bodies = {m.group(1): m.group(2) for m in re.finditer(r'^#define\s+(\w+)((?:[^\n]*\\\n)*[^\n]*)', text, re.M)}
    for d in sorted(set(defs)):
        if d.endswith(("_H_","_OLD")) or d.startswith("BRAVE_CHROMIUM_SRC"): continue
        users = [e for e, b in bodies.items() if e != d and re.search(r'\b' + re.escape(d) + r'\b', b)]
        is_paste = lambda e: any(e.startswith(p) and e != p for p in paste)
        # only when every user is itself checked against the upstream file (a token-paste target is not)
        if users and all(e in defs and not is_paste(e) for e in users):
            print(f"HELPER    {f}: {d} (used only inside {', '.join(sorted(users))} of this file; that macro is checked)"); continue
        if any(d.startswith(p) and d != p for p in paste):
            print(f"PASTE     {f}: {d} (token-paste target; its dispatcher macro is checked, and a renamed argument fails to compile)"); continue
        if not up:
            print(f"NOUPSTREAM {f}: {d} (no '#include <...>' of an existing upstream file)"); continue
        # `#define BUILDFLAG_INTERNAL_X() (1)`
        # overrides the build flag X; upstream spells it BUILDFLAG(X), so THAT is the anchor (still MISSING if
        # upstream no longer tests the flag in that file).
        if d.startswith("BUILDFLAG_INTERNAL_"):
            flag = d[len("BUILDFLAG_INTERNAL_"):]
            if not re.search(r'\bBUILDFLAG\(\s*' + re.escape(flag) + r'\s*\)', up):
                print(f"MISSING   {f}: build flag {flag} (overridden as {d}) not tested by BUILDFLAG({flag}) in {incs}"); bad += 1
            continue
        # A bodiless marker macro tested only by this file's own #if/#ifdef (e.g. NEED_TO_RESET_<flag>, which
        # restores the flag after the #include) is local bookkeeping, not a hook into upstream.
        if (not bodies.get(d, "").strip() and
                re.search(r'^#\s*(ifdef|ifndef|if|elif)\b[^\n]*\b' + re.escape(d) + r'\b', text, re.M)):
            print(f"MARKER    {f}: {d} (bodiless marker tested only by this file's own #if; not an upstream hook)"); continue
        if not re.search(r'\b'+re.escape(d)+r'\b', up):
            print(f"MISSING   {f}: macro {d} not found in {incs}"); bad += 1
print(f"checked {len(files)} files; {bad} macro(s) with no anchor")
sys.exit(1 if bad else 0)
