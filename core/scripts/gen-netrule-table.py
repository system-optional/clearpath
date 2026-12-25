#!/usr/bin/env python3
"""Generates the address table from the shared contract's own text.

Source: NETWORK_POLICY_CONTRACT.md section 6, table version SUT-2025-10-09b, which the address-table consumers use by
reference. This script READS that file; it never writes outside the project.

  gen-netrule-table.py --contract <NETWORK_POLICY_CONTRACT.md> --out <address_table.inc> --vectors <vectors.json> \
                       --excerpt <core/data/netrule/NPC1_SECTION6.md>
        writes the C++ table, the test vectors and an excerpt of section 6 (with the contract's SHA-256)
  gen-netrule-table.py --check --contract <...> --out <...> --vectors <...> --excerpt <...>
        writes nothing; exit code 1 if any of the three files differs from what the contract's text gives today.
        Without --contract the check is made against the excerpt (for a contributor who does not have the contract file).

What is derived, and how it is cross-checked:
  * every registry row's verdict is computed from its four attribute cells by rule 2 ("unknown means deny") and must
    equal the row's own Result cell, except a row whose Result names a product exclusion;
  * the product exclusions PX1..PX4 are read from their table; PX2 is the one written as prose and is checked to be
    exactly "outside 2000::/3";
  * the test vectors are computed by the reference function below (Python's ipaddress module), which is independent
    of the C++ lookup that the unit test runs them through.
"""
import argparse, hashlib, ipaddress, json, re, sys

def section6(text):
    m = re.search(r"^## 6\. Address classification rule.*?(?=^## 7\. |\Z)", text, re.S | re.M)
    if not m: sys.exit("section 6 not found in the contract")
    return m.group(0)

def parse(sec):
    ver = re.search(r"table version `([A-Za-z0-9-]+)`", sec)
    if not ver: sys.exit("table version not found")
    rows, px = [], []
    for line in sec.splitlines():
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        if len(cells) == 7 and cells[0].startswith("`"):
            blocks = re.findall(r"`([0-9a-fA-F:./]+)`", cells[0])
            name, dest, fwd, glob, res, result = cells[1:]
            attrs = [re.sub(r"\s*\[\d+\]", "", a) for a in (dest, fwd, glob, res)]
            deny = not (attrs[0] == "True" and attrs[1] == "True" and attrs[2] == "True" and attrs[3] == "False")
            said_deny = "deny" in result and "not denied" not in result
            if "product exclusion" in result:
                if deny: sys.exit(f"row {blocks}: marked as product exclusion but rule 2 already denies it")
            elif deny != said_deny:
                sys.exit(f"row {blocks}: rule 2 gives {'deny' if deny else 'allow'} but the Result cell says '{result}'")
            for b in blocks:
                rows.append({"block": b, "name": name, "attrs": attrs, "deny": deny})
        elif len(cells) == 4 and re.fullmatch(r"PX\d", cells[0]):
            ranges = re.findall(r"`([0-9a-fA-F:./]+)`", cells[1])
            if cells[0] == "PX2":
                if ranges[:1] != ["2000::/3"] or "outside" not in cells[1]: sys.exit("PX2 is not 'outside 2000::/3'")
                px.append({"id": "PX2", "outside": "2000::/3"})
            else:
                for r in ranges: px.append({"id": cells[0], "block": r})
    if len(rows) < 40 or len([p for p in px]) < 5: sys.exit(f"table looks incomplete: {len(rows)} rows, {len(px)} exclusions")
    seen = set()
    for r in rows:
        n = ipaddress.ip_network(r["block"], strict=True)
        if n in seen: sys.exit(f"duplicate block {n}")
        seen.add(n)
    return ver.group(1), rows, px

def reference(addr, rows, px):
    """Section 6 of the network policy contract, rules 1-5, for an ipaddress object. Returns (allowed, reason, entry)."""
    best = None
    for r in rows:
        n = ipaddress.ip_network(r["block"])
        if n.version == addr.version and addr in n and (best is None or n.prefixlen > ipaddress.ip_network(best["block"]).prefixlen):
            best = r
    if best is not None and best["deny"]: return (False, "registry", best["block"])
    for p in px:
        if "outside" in p:
            if addr.version == 6 and addr not in ipaddress.ip_network(p["outside"]): return (False, "exclusion", p["id"])
        else:
            n = ipaddress.ip_network(p["block"])
            if n.version == addr.version and addr in n: return (False, "exclusion", p["id"])
    return (True, "none", best["block"] if best else "")

def vectors(rows, px):
    out, seen = [], set()
    def add(a, why):
        a = ipaddress.ip_address(a)
        if (str(a), why) in seen: return
        seen.add((str(a), why))
        ok, reason, entry = reference(a, rows, px)
        out.append({"address": str(a), "allowed": ok, "reason": reason, "entry": entry, "case": why})
    nets = [ipaddress.ip_network(r["block"]) for r in rows] + [ipaddress.ip_network(p["block"]) for p in px if "block" in p] + [ipaddress.ip_network("2000::/3")]
    for n in nets:
        first, last = n.network_address, n.broadcast_address
        add(first, f"first of {n}"); add(last, f"last of {n}")
        if n.num_addresses > 2: add(first + n.num_addresses // 2, f"middle of {n}")
        if int(first) > 0: add(first - 1, f"just below {n}")
        if int(last) < (2 ** n.max_prefixlen) - 1: add(last + 1, f"just above {n}")
    for a, why in [("8.8.8.8", "ordinary public IPv4"), ("1.1.1.1", "ordinary public IPv4"), ("104.16.0.1", "ordinary public IPv4"),
                   ("169.254.169.254", "cloud metadata address"), ("fd00:ec2::254", "cloud metadata address, IPv6"),
                   ("2606:4700:4700::1111", "ordinary public IPv6"), ("2a00:1450:4001:81c::200e", "ordinary public IPv6"),
                   ("::ffff:8.8.8.8", "IPv4-mapped public address"), ("::ffff:127.0.0.1", "IPv4-mapped loopback"), ("::ffff:10.0.0.1", "IPv4-mapped private"),
                   ("64:ff9b::808:808", "translated public IPv4 (PX3)"), ("64:ff9b::7f00:1", "translated loopback (PX3)"),
                   ("2002:808:808::1", "6to4 of a public IPv4"), ("2001:0:4136:e378:8000:63bf:3fff:fdd2", "Teredo"),
                   ("ff02::1", "IPv6 multicast (PX2)"), ("fec0::1", "old site-local (PX2)"), ("4000::1", "outside 2000::/3"), ("::2", "outside 2000::/3"),
                   ("224.0.0.1", "IPv4 multicast (PX1)"), ("239.255.255.250", "IPv4 multicast (PX1)"), ("100.63.255.255", "just below shared space"),
                   ("192.0.0.9", "not denied: PCP anycast"), ("192.0.0.10", "not denied: TURN anycast"), ("192.0.0.11", "inside 192.0.0.0/24, not a listed /32")]:
        add(a, why)
    return out

def render_inc(ver, rows, px, sha):
    L = ["// GENERATED from the IANA special-purpose address registries. DO NOT EDIT.",
         f"// Table version: {ver}",
         "// {family, prefix bytes, prefix length, deny by rule 2, registry block as written}",
         f'inline constexpr char kAddressTableVersion[] = "{ver}";',
         "inline constexpr RegistryEntry kRegistryEntries[] = {"]
    for r in rows:
        n = ipaddress.ip_network(r["block"])
        b = n.network_address.packed.ljust(16, b"\0")
        L.append("    {%d, {%s}, %d, %s, \"%s\"},  // %s: %s" % (n.version, ", ".join("0x%02x" % x for x in b), n.prefixlen, "true" if r["deny"] else "false", r["block"], r["name"], "/".join(r["attrs"])))
    L.append("};")
    L.append("// Product exclusions (rule 3). {family, prefix bytes, prefix length, id}")
    L.append("inline constexpr ExclusionEntry kProductExclusions[] = {")
    for p in px:
        if "block" in p:
            n = ipaddress.ip_network(p["block"]); b = n.network_address.packed.ljust(16, b"\0")
            L.append("    {%d, {%s}, %d, \"%s\"},  // %s" % (n.version, ", ".join("0x%02x" % x for x in b), n.prefixlen, p["id"], p["block"]))
    L.append("};")
    o = [p for p in px if "outside" in p][0]; n = ipaddress.ip_network(o["outside"]); b = n.network_address.packed
    L.append("// PX2: every IPv6 address outside this block is prohibited.")
    L.append("inline constexpr ExclusionEntry kIpv6GlobalUnicast = {6, {%s}, %d, \"PX2\"};  // %s" % (", ".join("0x%02x" % x for x in b), n.prefixlen, o["outside"]))
    return "\n".join(L) + "\n"

ap = argparse.ArgumentParser()
ap.add_argument("--contract"); ap.add_argument("--out", required=True); ap.add_argument("--vectors", required=True); ap.add_argument("--excerpt", required=True)
ap.add_argument("--check", action="store_true")
a = ap.parse_args()
if a.contract:
    raw = open(a.contract, "rb").read(); sha = hashlib.sha256(raw).hexdigest(); sec = section6(raw.decode())
    excerpt = f"<!-- Excerpt of section 6 of the network policy contract, edited for publication. Read-only input of core/scripts/gen-netrule-table.py. The shared contract is the authority; this copy exists so that the table can be re-checked without the shared folder. Contract SHA-256: {sha} -->\n\n" + sec
else:
    excerpt = open(a.excerpt).read(); sha = re.search(r"Contract SHA-256: ([0-9a-f]{64})", excerpt).group(1); sec = section6(excerpt)
ver, rows, px = parse(sec)
files = {a.out: render_inc(ver, rows, px, sha), a.excerpt: excerpt,
         a.vectors: json.dumps({"table_version": ver, "contract_sha256": sha, "registry_rows": len(rows), "vectors": vectors(rows, px)}, indent=1) + "\n"}
if a.check:
    bad = [p for p, want in files.items() if not (lambda p: __import__("os").path.exists(p) and open(p).read() == want)(p)]
    if bad: print("NETRULE TABLE CHECK: FAIL - differs from the contract text:", *bad, sep="\n  "); sys.exit(1)
    print(f"NETRULE TABLE CHECK: PASS (version {ver}, {len(rows)} registry blocks, {len(px)} exclusions, contract sha256 {sha[:16]}..., {'contract file' if a.contract else 'excerpt only'})")
else:
    for p, want in files.items(): open(p, "w").write(want)
    v = json.loads(files[a.vectors])["vectors"]
    print(f"wrote table version {ver}: {len(rows)} registry blocks ({sum(r['deny'] for r in rows)} deny, {sum(not r['deny'] for r in rows)} not denied), {len(px)} exclusions, {len(v)} vectors ({sum(x['allowed'] for x in v)} allowed)")
