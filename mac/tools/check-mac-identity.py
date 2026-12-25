#!/usr/bin/env python3
"""ClearPath macOS: checks that the Mac identity of the three builds is consistent and never Brave's. Runs anywhere
(reads source files only).
  check-mac-identity.py <brave-core dir>        exit 0 = all PASS
Checks:
  1. BRANDING.mac-{release,dev,localtest}: distinct bundle ids and app names; no Brave id or team.
  2. web3_names.h kOwnMacBundleIds == the three BRANDING bundle ids.
  3. build/config.gni Mac profile folders == web3_flavor::PackageName() of each build; distinct; not BraveSoftware.
  4. Keychain names (chromium_src/.../keychain_password_mac.mm): one per build, distinct, none "Brave".
  5. Icons: app.icns (valid ICNS, 1024 px entry) and AppIcon.appiconset for each build; not Brave's files.
  6. Sparkle off by default (build/config.gni).
  7. The start-up guard (brave_main_delegate.cc) and "use-mock-keychain" test-only rule include macOS."""
import hashlib, json, os, re, struct, sys

b = sys.argv[1]
fails = []


def check(ok, what):
    print(("PASS " if ok else "FAIL ") + what)
    if not ok:
        fails.append(what)


def read(p):
    return open(os.path.join(b, p), encoding="utf-8").read()


FLAVORS = ("release", "dev", "localtest")
brand = {}
for f in FLAVORS:
    kv = dict(l.split("=", 1) for l in read(f"app/theme/brave/BRANDING.mac-{f}").splitlines() if "=" in l)
    brand[f] = kv
ids = [brand[f]["MAC_BUNDLE_ID"] for f in FLAVORS]
names = [brand[f]["PRODUCT_FULLNAME"] for f in FLAVORS]
check(len(set(ids)) == 3, f"1 bundle ids distinct: {ids}")
check(len(set(names)) == 3, f"1 app names distinct: {names}")
check(not any("brave" in i.lower() for i in ids), "1 no Brave bundle id")
check(all(brand[f]["MAC_TEAM_ID"] != "KL8N8XSYF4" for f in FLAVORS), "1 no Brave team id")
check(all("Brave" not in brand[f]["PRODUCT_FULLNAME"] for f in FLAVORS), "1 no Brave product name")

m = re.search(r"kOwnMacBundleIds\[\]\s*=\s*\{([^}]*)\}", read("browser/web3/web3_names.h"))
code_ids = re.findall(r'"([^"]+)"', m.group(1)) if m else []
check(sorted(code_ids) == sorted(ids), f"2 kOwnMacBundleIds {code_ids} == BRANDING ids")

cfg = read("build/config.gni")
mac_block = cfg[cfg.index("} else if (is_mac) {"):]
dirs = dict(re.findall(r'web3_build_flavor == "(\w+)"\) \{\s*brave_product_dir_name = "([^"]+)"', mac_block))
dirs["dev"] = re.search(r'\} else \{\s*brave_product_dir_name = "([^"]+)"\s*\}', mac_block).group(1)
flavor_cc = read("components/web3_flavor/web3_flavor.cc")
pk = re.search(r"std::string_view PackageName\(\) \{(.*?)\n\}", flavor_cc, re.S).group(1)
pkg = re.findall(r'return "([^"]+)";', pk)  # release, localtest, dev (source order)
check(dirs.get("release") == pkg[0] and dirs.get("localtest") == pkg[1] and dirs.get("dev") == pkg[2],
      f"3 Mac profile folders {dirs} == PackageName() {pkg}")
check(len(set(dirs.values())) == 3 and not any("Brave" in d for d in dirs.values()), "3 folders distinct, not Brave's")

kc = read("chromium_src/components/os_crypt/common/keychain_password_mac.mm")
svc = re.findall(r'kBraveDefaultServiceName\(\s*"([^"]+)"\)', kc)
acc = re.findall(r'kBraveDefaultAccountName\(\s*"([^"]+)"\)', kc)
check(len(svc) == 3 and len(set(svc)) == 3 and not any("Brave" in s for s in svc), f"4 Keychain services {svc}")
check(len(acc) == 3 and len(set(acc)) == 3 and not any("Brave" in a for a in acc), f"4 Keychain accounts {acc}")
check("web3_flavor:buildflags" in read("patches/components-os_crypt-common-BUILD.gn.patch"), "4 os_crypt dep patch")

brave_icons = set()
for p in ("app/theme/brave/mac/app.icns", "app/theme/brave/mac/development/app.icns"):
    brave_icons.add(hashlib.sha256(open(os.path.join(b, p), "rb").read()).hexdigest())
for f in FLAVORS:
    d = os.path.join(b, f"app/theme/brave/mac/clearpath-{f}")
    data = open(os.path.join(d, "app.icns"), "rb").read()
    ok = data[:4] == b"icns" and struct.unpack(">I", data[4:8])[0] == len(data)
    types, i = [], 8
    while ok and i < len(data):
        types.append(data[i:i + 4]); i += struct.unpack(">I", data[i + 4:i + 8])[0]
    check(ok and b"ic10" in types, f"5 {f}: app.icns valid with 1024 px entry ({len(data)} bytes)")
    check(hashlib.sha256(data).hexdigest() not in brave_icons, f"5 {f}: not Brave's icon")
    cj = json.load(open(os.path.join(d, "AppIcon.appiconset", "Contents.json")))
    check(len(cj["images"]) == 10 and all(os.path.exists(os.path.join(d, "AppIcon.appiconset", e["filename"]))
                                          for e in cj["images"]), f"5 {f}: AppIcon.appiconset complete")

check(re.search(r"^\s*enable_sparkle = false$", cfg, re.M) is not None, "6 Sparkle off by default")
md = read("app/brave_main_delegate.cc")
check(re.search(r"BUILDFLAG\(IS_LINUX\) \|\| BUILDFLAG\(IS_WIN\) \|\|\s*\\?\s*BUILDFLAG\(IS_MAC\)", md) is not None,
      "7 start-up guard compiled for macOS")
check(re.search(r'#if BUILDFLAG\(IS_MAC\)[^#]*"use-mock-keychain"', flavor_cc) is not None,
      "7 use-mock-keychain is test-only on macOS")
print("RESULT", "PASS" if not fails else f"FAIL ({len(fails)})")
sys.exit(1 if fails else 0)
