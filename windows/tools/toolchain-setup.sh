#!/usr/bin/env bash
# Rebuilds the Microsoft toolchain for the ClearPath Windows cross build from nothing.
# Needs: Linux x64, FUSE (/dev/fuse + fusermount), network, Python 3 with venv.
# Running it means accepting Microsoft's Visual Studio / Windows SDK licence terms (xwin --accept-license).
# Result: toolchain/vs (case-insensitive ciopfs mount) + engine/src/build/win_toolchain.json.
#   tools/toolchain-setup.sh            (idempotent; re-run after a reboot only needs tools/toolchain-up.sh)
set -euo pipefail
W="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"; S="$W/engine/src"; T="$W/toolchain"
XV=0.10.0; X="$W/dl/xwin/xwin-$XV-x86_64-unknown-linux-musl/xwin"
mkdir -p "$W/dl/xwin" "$T/vs" "$T/vs.ciopfs"
[ -x "$X" ] || { curl -sSfL "https://github.com/Jake-Shadle/xwin/releases/download/$XV/xwin-$XV-x86_64-unknown-linux-musl.tar.gz" | tar xz -C "$W/dl/xwin"; }
# Google's helpers (pinned by SHA-1 files in the Chromium tree).
for p in "ciopfs build/ciopfs" "rc build/toolchain/win/rc/linux64/rc"; do set -- $p
  [ -x "$S/$2" ] || { curl -sSfL -o "$S/$2" "https://storage.googleapis.com/chromium-browser-clang/$1/$(cat "$S/$2.sha1")"; chmod +x "$S/$2"; }
  echo "$(cat "$S/$2.sha1")  $S/$2" | sha1sum -c; done
mountpoint -q "$T/vs" || "$S/build/ciopfs" "$T/vs.ciopfs" "$T/vs"
V="$T/vs/win"; M="$V/VC/Tools/MSVC/14.52"; K="$V/Windows Kits/10"
if [ ! -e "$K/Include/10.0.28000.0/um/windows.h" ]; then
  "$X" --accept-license --cache-dir "$T/xwin-cache" --manifest-version 18 --arch x86_64 --include-atl splat \
       --use-winsysroot-style --preserve-ms-arch-notation --disable-symlinks --copy --output "$V"
  mv "$K/Include/10.0.28000" "$K/Include/10.0.28000.0"; mv "$K/Lib/10.0.28000" "$K/Lib/10.0.28000.0"
  # CRT .pdb files (lld-link LNK4099 otherwise): a second splat with symbols, only the .pdb files kept.
  "$X" --accept-license --cache-dir "$T/xwin-cache" --manifest-version 18 --arch x86_64 --include-atl splat \
       --include-debug-symbols --use-winsysroot-style --preserve-ms-arch-notation --disable-symlinks --output "$T/pdb-tmp"
  find "$T/pdb-tmp" -name '*.pdb' -exec cp {} "$M/lib/x64/" \; ; rm -rf "$T/pdb-tmp"
fi
# Further Microsoft files from the same VS manifest 18, each checked against the manifest's SHA-256.
"$T/pyenv/bin/python" -c "import pymsi" 2>/dev/null || { python3 -m venv "$T/pyenv"; "$T/pyenv/bin/pip" install -q pymsi; }
"$T/pyenv/bin/python" -I - "$T" "$V" <<'PY'
import glob, hashlib, json, os, sys, urllib.request, zipfile, io, pathlib
T, V = sys.argv[1], sys.argv[2]
mans = [json.load(open(f)) for f in glob.glob(os.path.join(T, "xwin-cache/dl/pkg_manifest_*.vsman"))]
pk = {p["id"]: p for m in mans for p in m["packages"] if "14.52" in json.dumps(p.get("version", "")) or "28000" in p["id"] or True}
def fetch(pl):
    d = urllib.request.urlopen(pl["url"]).read(); assert hashlib.sha256(d).hexdigest() == pl["sha256"].lower(), pl["fileName"]; return d
def vsix(pid):
    for m in mans:
        for p in m["packages"]:
            if p["id"] == pid and ("14.52" in p.get("version", "") or pid.startswith("Microsoft.VC.14.52")):
                return zipfile.ZipFile(io.BytesIO(fetch(p["payloads"][0])))
    raise SystemExit("not in manifest: " + pid)
red = os.path.join(V, "VC/redist/x64")
if not os.path.exists(os.path.join(red, "msvcp140.dll")):
    z = vsix("Microsoft.VC.14.52.CRT.Redist.X64.base"); os.makedirs(red, exist_ok=True)
    for n in z.namelist():
        if "/x64/Microsoft.VC145.CRT/" in n and n.endswith(".dll"): open(os.path.join(red, os.path.basename(n)), "wb").write(z.read(n))
dia = os.path.join(V, "DIA SDK")
if not os.path.exists(os.path.join(dia, "include/dia2.h")):
    z = vsix("Microsoft.VisualCpp.DIA.SDK")
    for n in z.namelist():
        if n.startswith("Contents/DIA%20SDK/"):
            out = os.path.join(dia, n[len("Contents/DIA%20SDK/"):]); os.makedirs(os.path.dirname(out), exist_ok=True); open(out, "wb").write(z.read(n))
d3d = os.path.join(V, "Windows Kits/10/Redist/D3D/x64/d3dcompiler_47.dll")
if not os.path.exists(d3d):
    import pymsi
    from pymsi.thirdparty.refinery.cab import Cabinet
    sdk = [p for m in mans for p in m["packages"] if p["id"] == "Win11SDK_10.0.28000"][0]
    idx = {pl["fileName"]: pl for pl in sdk["payloads"]}
    tmp = os.path.join(T, "sdk-msi-tmp"); os.makedirs(tmp, exist_ok=True)
    msi_p = os.path.join(tmp, "tools.msi"); open(msi_p, "wb").write(fetch(idx["Installers/Windows SDK for Windows Store Apps Tools-x86_en-us.msi"]))
    m = pymsi.Msi(pymsi.Package(pathlib.Path(msi_p)), False)
    f = [f for f in m.files.values() if f.name.lower() == "d3dcompiler_47.dll" and "Redist" in str(f.component.directory.name) or (f.name.lower() == "d3dcompiler_47.dll" and f.media._cabinet == "61d57a7a82309cd161a854a6f4619e52.cab")][0]
    cab = Cabinet(memoryview(fetch(idx["Installers/" + f.media._cabinet]))); cab.process()
    data = [bytes(c.decompress()) for c in cab.get_files() if c.name == f.id][0]
    os.makedirs(os.path.dirname(d3d), exist_ok=True); open(d3d, "wb").write(data)
print("microsoft files ok")
PY
# Chromium's toolchain description (the documented layout of package_from_installed.py), written by hand.
python3 - "$V" "$S/build/win_toolchain.json" <<'PY'
import collections, json, os, sys
V, out = sys.argv[1], sys.argv[2]; v = ["VC", "Tools", "MSVC", "14.52"]; w = "10.0.28000.0"; K = ["Windows Kits", "10"]
for cpu in ("x64", "x86", "arm64"):
    e = collections.OrderedDict()
    e["VSINSTALLDIR"] = [[".\\"]]; e["VCINSTALLDIR"] = [["VC\\"]]
    e["INCLUDE"] = [K + ["Include", w, "um"], K + ["Include", w, "shared"], K + ["Include", w, "winrt"], K + ["Include", w, "ucrt"], v + ["include"], v + ["atlmfc", "include"]]
    e["LIBPATH"] = [v + ["lib", "x86", "store", "references"], K + ["UnionMetadata", w]]
    e["VCToolsInstallDir"] = [v[:-1] + [v[-1] + os.sep]]
    e["PATH"] = [K + ["bin", w, "x64"], v + ["bin", "HostX64", "x64"]]
    e["LIB"] = [v + ["lib", cpu], K + ["Lib", w, "um", cpu], K + ["Lib", w, "ucrt", cpu], v + ["atlmfc", "lib", cpu]]
    os.makedirs(os.path.join(V, *K, "bin"), exist_ok=True)
    json.dump({"env": e}, open(os.path.join(V, *K, "bin", f"SetEnv.{cpu}.json"), "w"), indent=2)
    for k in ("INCLUDE", "LIB", "LIBPATH", "PATH"):
        for parts in e[k]: os.makedirs(os.path.join(V, *parts), exist_ok=True)
cl = os.path.join(V, *v, "bin", "HostX64", "x64", "cl.exe")
open(cl, "w").write("placeholder: ClearPath Windows cross build uses clang-cl; this file is only located by build/toolchain/win/setup_toolchain.py, never run\n")
for a in ("x86", "arm64"): os.makedirs(os.path.join(V, "VC", "redist", a), exist_ok=True)
json.dump({"path": V, "version": "2026", "win_sdk": os.path.join(V, *K), "wdk": "",
           "runtime_dirs": [os.path.join(V, "VC", "redist", a) for a in ("x64", "x86", "arm64")]}, open(out, "w"), indent=2)
print("toolchain description written:", out)
PY
# Clang's Windows runtime libraries (Chromium's update.py does this only when target_os contains "win").
( cd "$S/tools/clang/scripts" && python3 -c "
import update as u, os
d = os.path.abspath('../../../third_party/llvm-build/Release+Asserts')
if not os.path.isdir(os.path.join(d, 'lib/clang', os.listdir(os.path.join(d, 'lib/clang'))[0], 'lib/windows')):
    u.DownloadAndUnpack(u.GetPlatformUrlPrefix('win') + 'clang-win-runtime-library-%s.tar.xz' % u.PACKAGE_VERSION, d)
print('clang windows runtime ok')" )
grep -q '^use_brave_hermetic_toolchain=true' "$S/brave/.env" 2>/dev/null || echo "use_brave_hermetic_toolchain=true" >> "$S/brave/.env"
python3 "$S/build/vs_toolchain.py" get_toolchain_dir | head -3
