// Independent check of ENS names (without ClearPath's code): namehash -> ENS registry resolver(node) -> the
// resolver's contenthash(node), each through two unrelated public Ethereum RPC services. Read-only eth_call.
import { createHash } from "node:crypto";
const keccak = (b) => createHash("keccak-256").update(b).digest();
const namehash = (n) => n.split(".").reverse().reduce((node, l) => keccak(Buffer.concat([node, keccak(Buffer.from(l))])), Buffer.alloc(32));
const REGISTRY = "0x00000000000C2E074eC69A0dFb2997BA6C7d2e1e";
const RPCS = ["https://ethereum-rpc.publicnode.com/", "https://eth.drpc.org/"];
const call = async (rpc, to, data) => { const r = await fetch(rpc, { method: "POST", headers: { "content-type": "application/json" },
  body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "eth_call", params: [{ to, data }, "latest"] }), signal: AbortSignal.timeout(20000) });
  const j = await r.json(); if (j.error) throw new Error(JSON.stringify(j.error)); return j.result; };
for (const name of process.argv.slice(2)) {
  const node = namehash(name).toString("hex"); const res = {};
  for (const rpc of RPCS) {
    try {
      const resolver = "0x" + (await call(rpc, REGISTRY, "0x0178b8bf" + node)).slice(26);           // resolver(bytes32)
      const raw = await call(rpc, resolver, "0xbc1c58d1" + node);                                      // contenthash(bytes32)
      const b = Buffer.from(raw.slice(2), "hex"); const len = Number(b.readBigUInt64BE(56)); const ch = b.subarray(64, 64 + len).toString("hex");
      res[rpc] = { resolver, contenthash: ch, kind: ch.startsWith("e301") ? "ipfs" : ch.startsWith("e501") ? "ipns" : ch.startsWith("90b2c6") ? "arweave?" : ch ? "other" : "none" };
    } catch (e) { res[rpc] = { error: String(e.message).slice(0, 120) }; }
  }
  const v = Object.values(res); console.log(JSON.stringify({ name, servers_agree: v.length === 2 && JSON.stringify(v[0]) === JSON.stringify(v[1]), ...v[0] }));
}
