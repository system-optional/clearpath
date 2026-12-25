// Independent check of Unstoppable Domains (UNS) names, without ClearPath's code.
// Usage: node tools/uns-check.mjs name1 name2 ...
// For each name: computes the UNS token id (namehash, keccak-256), then asks the
// official UNS ProxyReader on Polygon and on Base, each through TWO unrelated public
// RPC services, for owner + resolver + the records that say where the website is.
// Read-only eth_call; sends only the names given on the command line.
import { createHash } from 'node:crypto';

const keccak = (buf) => createHash('keccak-256').update(buf).digest();
function namehash(name) {
  let node = Buffer.alloc(32);
  if (!name) return node;
  for (const label of name.split('.').reverse()) {
    node = keccak(Buffer.concat([node, keccak(Buffer.from(label, 'utf8'))]));
  }
  return node;
}

const KEYS = ['dweb.ipfs.hash', 'ipfs.html.value', 'browser.redirect_url',
  'ipfs.redirect_domain.value', 'dns.A', 'dns.CNAME', 'dweb.arweave.hash'];
const CHAINS = {
  polygon: { reader: '0x91EDd8708062bd4233f4Dd0FCE15A7cb4d500091',
    rpcs: ['https://polygon-bor-rpc.publicnode.com/', 'https://polygon.drpc.org/'] },
  base: { reader: '0x78c4b414e1abdf0de267deda01dffd4cd0817a16',
    rpcs: ['https://base-rpc.publicnode.com/', 'https://base.drpc.org/'] },
};

const word = (n) => { const b = Buffer.alloc(32); b.writeBigUInt64BE(BigInt(n), 24); return b; };
const pad = (b) => Buffer.concat([b, Buffer.alloc((32 - (b.length % 32)) % 32)]);
function encodeGetData(keys, tokenId) {
  // getData(string[] keys, uint256 tokenId) selector 0x91015f6b
  const strs = keys.map((k) => Buffer.concat([word(k.length), pad(Buffer.from(k))]));
  const heads = []; let off = 32 * keys.length;
  for (const s of strs) { heads.push(word(off)); off += s.length; }
  const arr = Buffer.concat([word(keys.length), ...heads, ...strs]);
  return '0x91015f6b' + Buffer.concat([word(64), tokenId, arr]).toString('hex');
}
function decodeGetData(hex) {
  const b = Buffer.from(hex.slice(2), 'hex');
  const u = (o) => Number(b.readBigUInt64BE(o + 24));
  const resolver = '0x' + b.subarray(12, 32).toString('hex');
  const owner = '0x' + b.subarray(44, 64).toString('hex');
  const vo = u(64); const n = u(vo); const values = [];
  for (let i = 0; i < n; i++) {
    const so = vo + 32 + u(vo + 32 + 32 * i); const len = u(so);
    values.push(b.subarray(so + 32, so + 32 + len).toString('utf8'));
  }
  return { resolver, owner, values };
}
async function call(rpc, to, data) {
  const r = await fetch(rpc, { method: 'POST', headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'eth_call', params: [{ to, data }, 'latest'] }),
    signal: AbortSignal.timeout(20000) });
  const j = await r.json();
  if (j.error) throw new Error(JSON.stringify(j.error));
  return j.result;
}

for (const name of process.argv.slice(2)) {
  const id = namehash(name.toLowerCase());
  const out = { name, tokenId: '0x' + id.toString('hex'), chains: {} };
  for (const [chain, c] of Object.entries(CHAINS)) {
    const answers = [];
    for (const rpc of c.rpcs) {
      try {
        const d = decodeGetData(await call(rpc, c.reader, encodeGetData(KEYS, id)));
        answers.push({ rpc, ...d });
      } catch (e) { answers.push({ rpc, error: String(e.message || e).slice(0, 160) }); }
    }
    const ok = answers.filter((a) => !a.error);
    const agree = ok.length === 2 && JSON.stringify({ ...ok[0], rpc: 0 }) === JSON.stringify({ ...ok[1], rpc: 0 });
    const a = ok[0];
    const registered = a && !/^0x0{40}$/.test(a.owner);
    out.chains[chain] = !a ? { errors: answers.map((x) => x.error) } : {
      registered, servers_agree: agree, owner: a.owner, resolver: a.resolver,
      records: Object.fromEntries(KEYS.map((k, i) => [k, a.values[i]]).filter(([, v]) => v)),
    };
  }
  console.log(JSON.stringify(out, null, 1));
}
