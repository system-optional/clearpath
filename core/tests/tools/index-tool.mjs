// The index format "clearpath-index/1" in JavaScript: a SECOND, independent implementation of what the browser and
// the Indexer do in C++ (components/web3_index). It exists so that the format has two readers and two writers that
// must agree byte for byte, and so that tests can play a publisher.
//   import { ... } from "./index-tool.mjs"             the functions below
//   node tools/index-tool.mjs vectors > vectors/index-vectors.json
//                                                      test vectors: valid and hostile manifests and pieces, each with
//                                                      the verdict the specification gives
//   node tools/index-tool.mjs check <bundle file> [--dev-key]
//                                                      reads a bundle the way a browser would and prints what it holds
// Nothing here is part of the browser.
import { createHash, createPrivateKey, createPublicKey, sign as nodeSign, verify as nodeVerify } from "node:crypto";
import { readFileSync } from "node:fs";

export const FORMAT = "clearpath-index/1";
export const MAGIC = "clearpath-index-manifest/1\n";
export const DOMAIN = "clearpath-index-manifest-v1\n";
export const BUNDLE_MAGIC = "clearpath-index-bundle/1\n";
export const LIMITS = { manifest: 256 * 1024, piece: 1024 * 1024, pieces: 1024, line: 4096, entries: 20000, name: 253, root: 512, title: 160, desc: 400, cats: 8, cat: 32 };
export const DEV_PHRASE = "ClearPath index DEVELOPMENT key 1 - public, not secret, never accepted for an index from the network";
export const FACTS = ["registered", "record", "resolves", "content", "broken", "web2", "parked"];
const KINDS = ["none", "ipfs", "ipns", "arweave", "web2"], TYPES = ["unknown", "site", "application", "document", "media"];

export const sha256 = (b) => createHash("sha256").update(b).digest();
export const hex = (b) => Buffer.from(b).toString("hex");
/** A key pair from a 32-byte seed. */
export function keyFromSeed(seed) {
  const privateKey = createPrivateKey({ key: Buffer.concat([Buffer.from("302e020100300506032b657004220420", "hex"), Buffer.from(seed)]), format: "der", type: "pkcs8" });
  const publicKey = Buffer.from(createPublicKey(privateKey).export({ format: "jwk" }).x, "base64url");
  return { privateKey, publicKey, id: hex(sha256(publicKey)) };
}
export const devKey = () => keyFromSeed(sha256(Buffer.from(DEV_PHRASE)));
export const testKey = (label) => keyFromSeed(sha256(Buffer.from("test publisher key: " + label)));

const TS = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/;
export const timestamp = (date) => new Date(date).toISOString().replace(/\.\d{3}Z$/, "Z");
const isTimestamp = (t) => typeof t === "string" && TS.test(t) && !Number.isNaN(Date.parse(t)) && timestamp(Date.parse(t)) === t && Number(t.slice(0, 4)) >= 2020 && Number(t.slice(0, 4)) <= 2200;
const isHash = (t) => typeof t === "string" && /^[0-9a-f]{64}$/.test(t);
const isUint = (n, max = 2 ** 53 - 1) => Number.isInteger(n) && n >= 0 && n <= max;
const str = (t) => '"' + t.replace(/["\\]/g, (c) => "\\" + c) + '"';

// ---- manifest
const piecesJson = (list) => "[" + list.map((p) => `{"sha256":"${p.sha256}","size":${p.size}}`).join(",") + "]";
/** The manifest's JSON line in the format's one spelling. m: { publisher, sequence, created, expires, previous ("" or hex), entries, snapshot (array or null), update ({from, pieces} or null) } */
export const manifestJson = (m) => `{"format":"${FORMAT}","publisher":"${m.publisher}","sequence":${m.sequence},"created":"${m.created}","expires":"${m.expires}","previous":"${m.previous}","entries":${m.entries},"snapshot":${m.snapshot ? piecesJson(m.snapshot) : "null"},"update":${m.update ? `{"from":${m.update.from},"pieces":${piecesJson(m.update.pieces)}}` : "null"}}`;
export function signManifest(m, key) {
  const json = manifestJson({ ...m, publisher: key.id });
  const signature = nodeSign(null, Buffer.from(DOMAIN + json), key.privateKey);
  return Buffer.from(`${MAGIC}${json}\ned25519 ${key.id} ${signature.toString("base64")}\n`);
}
export const unsignedManifest = (m) => Buffer.from(`${MAGIC}${manifestJson(m)}\nunsigned\n`);
function parseManifestJson(json) {
  let v; try { v = JSON.parse(json); } catch { return null; }
  if (!v || typeof v !== "object" || Array.isArray(v)) return null;
  const pieces = (list) => Array.isArray(list) && list.length <= LIMITS.pieces && list.every((p) => p && isHash(p.sha256) && isUint(p.size, LIMITS.piece) && p.size > 0);
  if (v.format !== FORMAT || !isHash(v.publisher) || !isUint(v.sequence) || v.sequence === 0 || !isTimestamp(v.created) || !isTimestamp(v.expires) || Date.parse(v.expires) <= Date.parse(v.created)) return null;
  if (!(v.previous === "" || isHash(v.previous)) || !isUint(v.entries)) return null;
  if (!(v.snapshot === null || pieces(v.snapshot))) return null;
  if (!(v.update === null || (v.update && isUint(v.update.from) && v.update.from > 0 && v.update.from < v.sequence && pieces(v.update.pieces)))) return null;
  if (v.snapshot === null && v.update === null) return null;
  if (v.previous === "" && v.update !== null) return null;
  // One spelling only: what was read must write back to the same bytes.
  try { if (manifestJson(v) !== json) return null; } catch { return null; }
  return v;
}
/**
 * Checks a manifest file the way the browser does. keys: [{ publicKey: Buffer, development: bool }];
 * origin: "network" | "install" | "user". Returns { error, manifest, fileSha256, unsigned }.
 */
export function verifyManifest(file, keys, origin, allowUnsigned = false) {
  file = Buffer.from(file);
  const fail = (error) => ({ error });
  if (file.length > LIMITS.manifest) return fail("too_large");
  const text = file.toString("latin1");
  if (!text.startsWith(MAGIC)) return fail("bad_magic");
  const jsonEnd = text.indexOf("\n", MAGIC.length);
  if (jsonEnd < 0 || jsonEnd === MAGIC.length) return fail("bad_structure");
  const sigEnd = text.indexOf("\n", jsonEnd + 1);
  if (sigEnd < 0 || sigEnd + 1 !== text.length) return fail("bad_structure");
  if (sigEnd - jsonEnd - 1 > 256) return fail("bad_signature_line");
  const jsonBytes = file.subarray(MAGIC.length, jsonEnd), sigLine = text.slice(jsonEnd + 1, sigEnd);
  let unsigned = false, signer = null;
  if (sigLine === "unsigned") {
    if (!allowUnsigned || origin !== "user") return fail("bad_signature_line");
    unsigned = true;
  } else {
    const f = sigLine.split(" ");
    if (f.length !== 3 || f[0] !== "ed25519" || !isHash(f[1])) return fail("bad_signature_line");
    const sig = Buffer.from(f[2], "base64");
    if (sig.length !== 64 || sig.toString("base64") !== f[2]) return fail("bad_signature_line");
    const key = keys.find((k) => hex(sha256(k.publicKey)) === f[1]);
    if (!key) return fail("unknown_key");
    if (key.development && origin !== "install") return fail("development_key_not_allowed");
    const pub = createPublicKey({ key: Buffer.concat([Buffer.from("302a300506032b6570032100", "hex"), key.publicKey]), format: "der", type: "spki" });
    if (!nodeVerify(null, Buffer.concat([Buffer.from(DOMAIN), jsonBytes]), pub, sig)) return fail("bad_signature");
    signer = f[1];
  }
  const manifest = parseManifestJson(jsonBytes.toString("utf8"));
  if (!manifest || Buffer.compare(Buffer.from(jsonBytes.toString("utf8")), jsonBytes) !== 0) return fail("bad_manifest");
  if (signer && manifest.publisher !== signer) return fail("bad_manifest");
  return { error: "ok", manifest, fileSha256: hex(sha256(file)), unsigned };
}
/** held: { sequence, fileSha256 } or null; now: ms since the epoch. */
export function planUpdate(manifest, held, now) {
  if (held && manifest.sequence <= held.sequence) return "refuse_rollback";
  if (Date.parse(manifest.expires) <= now) return "refuse_expired";
  if (Date.parse(manifest.created) > now + 24 * 3600 * 1000) return "refuse_not_yet_valid";
  if (held && manifest.update && manifest.update.from === held.sequence && manifest.previous === held.fileSha256) return "apply_update";
  if (manifest.snapshot) return "apply_snapshot";
  return "refuse_broken_chain";
}

// ---- entries
const NAME = /^[a-z0-9_-]+(\.[a-z0-9_-]+)+$/;
const BAD_TEXT = /[\u0000-\u001f\u007f-\u009f\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069\u2028\u2029\ufeff\ufff9-\ufffb]|[\u{e0000}-\u{e007f}]/u;
const nonChar = (t) => [...t].some((c) => (c.codePointAt(0) & 0xfffe) === 0xfffe);
const wellFormed = (t) => t.isWellFormed ? t.isWellFormed() : true;
const displayText = (t, max) => typeof t === "string" && wellFormed(t) && Buffer.byteLength(t) <= max && !BAD_TEXT.test(t) && !nonChar(t) && !(t.startsWith(" ") || t.endsWith(" "));
const PATH = /^(\/[A-Za-z0-9._~%-]+)*\/?$/;
function rootFor(kind, root) {
  if (typeof root !== "string" || root.length > LIMITS.root) return false;
  const slash = root.indexOf("/"), head = slash < 0 ? root : root.slice(0, slash), path = slash < 0 ? "" : root.slice(slash);
  const plainPath = path === "" || (path[0] === "/" && !path.includes("//") && /^[A-Za-z0-9/._~%-]*$/.test(path));
  if (kind === "none" || kind === "web2") return root === "";
  if (kind === "ipfs") return /^b[a-z2-7]{19,99}$/.test(head) && plainPath;
  if (kind === "ipns") return path === "" && /^k[a-z0-9]{1,127}$/.test(head);
  if (kind === "arweave") return /^[A-Za-z0-9_-]{43}$/.test(head) && plainPath;
  return false;
}
/** e: { op, name } for a removal; otherwise { op: "add"|"change", name, kind, root, facts: [...], type, title, desc, cats: [...], checked } */
export function validEntry(e) {
  if (!e || typeof e.name !== "string" || e.name.length > LIMITS.name || !NAME.test(e.name)) return false;
  if (e.op === "remove") return Object.keys(e).length === 2;
  if (e.op !== "add" && e.op !== "change") return false;
  if (!KINDS.includes(e.kind) || !TYPES.includes(e.type) || !rootFor(e.kind, e.root) || !displayText(e.title, LIMITS.title) || !displayText(e.desc, LIMITS.desc) || !isTimestamp(e.checked)) return false;
  if (!Array.isArray(e.facts) || !e.facts.every((f) => FACTS.includes(f)) || e.facts.join() !== FACTS.filter((f) => e.facts.includes(f)).join()) return false;
  if (!Array.isArray(e.cats) || e.cats.length > LIMITS.cats || !e.cats.every((c) => typeof c === "string" && /^[a-z0-9-]{1,32}$/.test(c)) || e.cats.some((c, i) => i > 0 && e.cats[i - 1] >= c)) return false;
  if ((e.kind === "web2") !== e.facts.includes("web2")) return false;
  if (e.facts.includes("content") && (e.kind === "none" || e.kind === "web2")) return false;
  if (e.facts.includes("parked") && (e.kind === "none" || e.kind === "web2" || e.facts.includes("content"))) return false;
  return true;
}
export function entryLine(e) {
  if (!validEntry(e)) throw new Error("not a valid entry: " + JSON.stringify(e));
  if (e.op === "remove") return `{"op":"remove","name":"${e.name}"}`;
  return `{"op":"${e.op}","name":"${e.name}","kind":"${e.kind}","root":"${e.root}","facts":[${e.facts.map((f) => `"${f}"`).join(",")}],"type":"${e.type}","title":${str(e.title)},"desc":${str(e.desc)},"cats":[${e.cats.map((c) => `"${c}"`).join(",")}],"checked":"${e.checked}"}`;
}
export const buildPiece = (entries) => Buffer.from(entries.map((e) => entryLine(e) + "\n").join(""));
export const pieceRef = (bytes) => ({ sha256: hex(sha256(bytes)), size: bytes.length });
/** Returns { error, entries, dropped }. endings: ["eth", "sns", ...] */
export function parsePiece(bytes, expected, snapshot, endings) {
  bytes = Buffer.from(bytes);
  if (bytes.length > LIMITS.piece) return { error: "too_large" };
  if (bytes.length !== expected.size || hex(sha256(bytes)) !== expected.sha256) return { error: "hash_mismatch" };
  const entries = []; let dropped = 0, pos = 0;
  while (pos < bytes.length) {
    const end = bytes.indexOf(0x0a, pos);
    if (end < 0) return { error: "bad_line" };
    const lineBytes = bytes.subarray(pos, end); pos = end + 1;
    if (lineBytes.length === 0 || lineBytes.length > LIMITS.line) return { error: "bad_line" };
    const line = lineBytes.toString("utf8");
    if (Buffer.compare(Buffer.from(line), lineBytes) !== 0) return { error: "bad_line" };   // not UTF-8
    let e; try { e = JSON.parse(line); } catch { return { error: "bad_line" }; }
    let same = false; try { same = validEntry(e) && entryLine(e) === line; } catch {}
    if (!same || (snapshot && e.op !== "add")) return { error: "bad_line" };
    if (!endings.includes(e.name.slice(e.name.lastIndexOf(".") + 1))) { dropped++; continue; }
    if (entries.length >= LIMITS.entries) return { error: "too_many_entries" };
    entries.push(e);
  }
  return { error: "ok", entries, dropped };
}

// ---- bundle
export const buildBundle = (manifestFile, pieces) => Buffer.concat([Buffer.from(`${BUNDLE_MAGIC}${manifestFile.length}\n`), manifestFile, ...pieces]);
export function splitBundle(file) {
  file = Buffer.from(file);
  if (file.subarray(0, BUNDLE_MAGIC.length).toString("latin1") !== BUNDLE_MAGIC) return null;
  const lengthEnd = file.indexOf(0x0a, BUNDLE_MAGIC.length), lengthText = file.subarray(BUNDLE_MAGIC.length, lengthEnd).toString("latin1");
  if (lengthEnd < 0 || !/^(0|[1-9]\d{0,6})$/.test(lengthText) || Number(lengthText) > LIMITS.manifest) return null;
  let pos = lengthEnd + 1; const manifestFile = file.subarray(pos, pos + Number(lengthText)); pos += Number(lengthText);
  if (manifestFile.length !== Number(lengthText)) return null;
  const text = manifestFile.toString("latin1"), jsonEnd = text.indexOf("\n", MAGIC.length);
  const m = text.startsWith(MAGIC) && jsonEnd > 0 ? parseManifestJson(manifestFile.subarray(MAGIC.length, jsonEnd).toString("utf8")) : null;
  if (!m || !m.snapshot) return null;
  const pieces = [];
  for (const p of m.snapshot) { if (pos + p.size > file.length) return null; pieces.push(file.subarray(pos, pos + p.size)); pos += p.size; }
  return pos === file.length ? { manifestFile, pieces } : null;
}

/**
 * A publisher, for tests: keeps its index and its chain of manifests in memory.
 *   const p = new Publisher(testKey("a")); p.publish(entries) -> { manifestFile, pieces: Map(sha256 -> bytes), manifest }
 * Each publish() after the first carries the changes as an update AND the complete index as a snapshot, unless told
 * otherwise ({ snapshot: false } / { update: false }).
 */
export class Publisher {
  constructor(key, { now = Date.now(), lifetimeDays = 30, pieceEntries = 2000 } = {}) { this.key = key; this.now = now; this.lifetimeDays = lifetimeDays; this.pieceEntries = pieceEntries; this.sequence = 0; this.sites = new Map(); this.previous = ""; this.pieces = new Map(); this.manifestFile = null; }
  // At most pieceEntries entries AND at most the format's piece limit (LIMITS.piece bytes) per piece: a publisher that
  // made a larger piece would be refused, rightly ("bad_manifest").
  chunks(entries) {
    const out = []; let cur = [], bytes = 0;
    for (const e of entries) {
      const n = Buffer.byteLength(entryLine(e) + "\n");
      if (cur.length && (cur.length >= this.pieceEntries || bytes + n > LIMITS.piece)) { out.push(buildPiece(cur)); cur = []; bytes = 0; }
      cur.push(e); bytes += n;
    }
    if (cur.length) out.push(buildPiece(cur));
    return out;
  }
  /** sites: array of entries WITHOUT "op" (the full new state of each), removed: array of names. */
  publish(sites, { removed = [], snapshot = true, update = true, sequenceStep = 1, created, expires } = {}) {
    const changes = [];
    for (const s of sites) { changes.push({ op: this.sites.has(s.name) ? "change" : "add", ...s }); this.sites.set(s.name, s); }
    for (const name of removed) if (this.sites.delete(name)) changes.push({ op: "remove", name });
    const from = this.sequence; this.sequence += sequenceStep;
    const refs = (list) => list.map((bytes) => { const r = pieceRef(bytes); this.pieces.set(r.sha256, bytes); return r; });
    const all = [...this.sites.values()].sort((a, b) => (a.name < b.name ? -1 : 1)).map((s) => ({ op: "add", ...s }));
    const m = { sequence: this.sequence, created: created || timestamp(this.now), expires: expires || timestamp(this.now + this.lifetimeDays * 86400000), previous: this.previous, entries: this.sites.size,
      snapshot: snapshot || from === 0 ? refs(this.chunks(all)) : null, update: update && from > 0 ? { from, pieces: refs(this.chunks(changes)) } : null };
    this.manifestFile = signManifest(m, this.key);
    this.previous = hex(sha256(this.manifestFile));
    this.manifest = { ...m, publisher: this.key.id };
    return { manifestFile: this.manifestFile, manifest: this.manifest, pieces: this.pieces };
  }
  bundle() { return buildBundle(this.manifestFile, this.manifest.snapshot.map((p) => this.pieces.get(p.sha256))); }
}

// ------------------------------------------------------------------ command line
const site = (name, extra = {}) => ({ name, kind: "ipfs", root: "bafybeie5nqv6kd3qnfjupgvz34woh3oksc3iau6abmyajn7qvtf6d2ho34", facts: ["registered", "record", "resolves", "content"], type: "site", title: "Title of " + name, desc: "What " + name + " is about.", cats: ["example"], checked: "2026-10-11T00:00:00Z", ...extra });
function vectors() {
  const b64 = (b) => Buffer.from(b).toString("base64");
  const A = testKey("vectors A"), B = testKey("vectors B"), DEV = devKey();
  const NOW = Date.parse("2026-10-12T00:00:00Z");
  const keysOf = (...ks) => ks.map((k) => ({ key: hex(k.publicKey), development: k === DEV }));
  const pub = new Publisher(A, { now: NOW });
  const first = pub.publish([site("alpha.eth"), site("beta.sns", { kind: "arweave", root: "bNbA3TEQVL60xlgCcqdz4ZPHFZ711cZ3hmkpGttDt_U/docs" }), site("gamma.crypto", { kind: "web2", root: "", facts: ["registered", "record", "web2"], type: "unknown" })]);
  const firstFile = Buffer.from(first.manifestFile), firstHash = hex(sha256(firstFile));
  const second = pub.publish([site("alpha.eth", { title: "Alpha, changed" }), site("delta.arns", { kind: "ipns", root: "k51qzi5uqu5dh4u614xioyw4n5wxhbgg1534ovnicmto2rv0th9sa2okjdorcp" })], { removed: ["beta.sns"] });
  const secondFile = Buffer.from(second.manifestFile);
  const m1 = first.manifest, m2 = second.manifest;
  const manifests = [], add = (label, file, expect, opts = {}) => manifests.push({ label, file: b64(file), keys: keysOf(...(opts.keys || [A])), origin: opts.origin || "network", allow_unsigned: !!opts.allowUnsigned, error: expect, ...(opts.more || {}) });
  const resign = (m, key = A) => signManifest(m, key);
  const rawSigned = (json, key = A) => Buffer.from(`${MAGIC}${json}\ned25519 ${key.id} ${nodeSign(null, Buffer.from(DOMAIN + json), key.privateKey).toString("base64")}\n`);
  const J = (m) => manifestJson({ ...m, publisher: A.id });
  add("first manifest (snapshot only)", firstFile, "ok", { more: { sequence: 1, entries: 3, snapshot_pieces: 1, has_update: false, file_sha256: firstHash } });
  add("second manifest (update and snapshot)", secondFile, "ok", { more: { sequence: 2, entries: 3, snapshot_pieces: 1, has_update: true, update_from: 1, previous: firstHash } });
  add("signed by a key that is not offered", firstFile, "unknown_key", { keys: [B] });
  add("no keys at all", firstFile, "unknown_key", { keys: [] });
  add("development key, file from the network", resign(m1, DEV), "development_key_not_allowed", { keys: [DEV] });
  add("development key, file chosen by the user", resign(m1, DEV), "development_key_not_allowed", { keys: [DEV], origin: "user" });
  add("development key, file in the install folder", resign(m1, DEV), "ok", { keys: [DEV], origin: "install", more: { sequence: 1, entries: 3, snapshot_pieces: 1, has_update: false } });
  const flip = (buf, at) => { const c = Buffer.from(buf); c[at] ^= 1; return c; };
  add("one bit of the JSON changed", flip(firstFile, MAGIC.length + 60), "bad_signature");
  add("one bit of the signature changed", (() => { const t = firstFile.toString(); const i = t.lastIndexOf(" ") + 5; return Buffer.from(t.slice(0, i) + (t[i] === "A" ? "B" : "A") + t.slice(i + 1)); })(), "bad_signature");
  add("signature of another manifest", Buffer.from(firstFile.toString().split("\n").slice(0, 2).join("\n") + "\n" + secondFile.toString().split("\n")[2] + "\n"), "bad_signature");
  add("signed without the domain line", Buffer.from(`${MAGIC}${J(m1)}\ned25519 ${A.id} ${nodeSign(null, Buffer.from(J(m1)), A.privateKey).toString("base64")}\n`), "bad_signature");
  add("signed under the rules-file domain", Buffer.from(`${MAGIC}${J(m1)}\ned25519 ${A.id} ${nodeSign(null, Buffer.from("clearpath-ruleset/1\n" + J(m1) + "\n"), A.privateKey).toString("base64")}\n`), "bad_signature");
  add("key B signs a manifest that names publisher A", Buffer.from(`${MAGIC}${J(m1)}\ned25519 ${B.id} ${nodeSign(null, Buffer.from(DOMAIN + J(m1)), B.privateKey).toString("base64")}\n`), "bad_manifest", { keys: [A, B] });
  add("unsigned, not allowed", unsignedManifest(m1), "bad_signature_line", { origin: "user" });
  add("unsigned, allowed, but from the network", unsignedManifest(m1), "bad_signature_line", { allowUnsigned: true });
  add("unsigned, file chosen by the user and accepted", unsignedManifest(m1), "ok", { origin: "user", allowUnsigned: true, more: { sequence: 1, entries: 3, snapshot_pieces: 1, has_update: false, unsigned: true } });
  add("empty", Buffer.alloc(0), "bad_magic");
  add("a protection rules file's first line", Buffer.from("clearpath-ruleset/1\n{}\ned25519 clearpath-dev-1 AAAA\n"), "bad_magic");
  add("magic line only", Buffer.from(MAGIC), "bad_structure");
  add("no signature line", Buffer.from(`${MAGIC}${J(m1)}\n`), "bad_structure");
  add("bytes after the signature line", Buffer.concat([firstFile, Buffer.from("x")]), "bad_structure");
  add("an empty line after the signature line", Buffer.concat([firstFile, Buffer.from("\n")]), "bad_structure");
  add("signature line that is not ed25519", Buffer.from(`${MAGIC}${J(m1)}\nrsa ${A.id} AAAA\n`), "bad_signature_line");
  add("signature that is not 64 bytes", Buffer.from(`${MAGIC}${J(m1)}\ned25519 ${A.id} AAAA\n`), "bad_signature_line");
  add("key id that is not 64 hex digits", Buffer.from(`${MAGIC}${J(m1)}\ned25519 clearpath-dev-1 ${"A".repeat(86)}==\n`), "bad_signature_line");
  // Correctly signed, but not a manifest in the format's one spelling.
  const bad = (label, json) => add(label, rawSigned(json), "bad_manifest");
  bad("a key the format does not have (a host)", J(m1).replace('"sequence":', '"origin":"https://evil.example","sequence":'));
  bad("a key the format does not have, at the end", J(m1).slice(0, -1) + ',"gateway":"https://evil.example/"}');
  bad("a piece with a url", J(m1).replace('"size":', '"url":"https://evil.example/piece","size":'));
  bad("a key given twice", J(m1).replace('"sequence":1', '"sequence":9,"sequence":1'));
  bad("keys in another order", J(m1).replace(/^\{"format":"clearpath-index\/1","publisher":"([0-9a-f]+)",/, '{"publisher":"$1","format":"clearpath-index/1",'));
  bad("a space after a colon", J(m1).replace('"sequence":', '"sequence": '));
  bad("a number written as 1.0", J(m1).replace('"sequence":1', '"sequence":1.0'));
  bad("a number written as a string", J(m1).replace('"sequence":1', '"sequence":"1"'));
  bad("sequence 0", J({ ...m1, sequence: 0 }));
  bad("a negative sequence", J(m1).replace('"sequence":1', '"sequence":-1'));
  bad("another format name", J(m1).replace(FORMAT, "clearpath-index/2"));
  bad("expires before created", J({ ...m1, expires: "2026-01-01T00:00:00Z" }));
  bad("a time with a fraction", J(m1).replace(m1.created, m1.created.replace("Z", ".000Z")));
  bad("a day that does not exist", J({ ...m1, created: "2026-02-30T00:00:00Z" }));
  bad("neither snapshot nor update", J({ ...m1, snapshot: null }));
  bad("an update without anything before it", J({ ...m1, update: { from: 1, pieces: m1.snapshot } }).replace('"sequence":1', '"sequence":2'));
  bad("an update from its own sequence", J({ ...m2, update: { from: 2, pieces: m2.update.pieces } }));
  bad("a piece of size 0", J({ ...m1, snapshot: [{ sha256: m1.snapshot[0].sha256, size: 0 }] }));
  bad("a piece larger than 1 MiB", J({ ...m1, snapshot: [{ sha256: m1.snapshot[0].sha256, size: 1048577 }] }));
  bad("a hash in upper case", J(m1).replace(m1.snapshot[0].sha256, m1.snapshot[0].sha256.toUpperCase()));
  bad("not JSON", "{not json");
  bad("a JSON array", "[1,2,3]");
  bad("escaped where the format does not escape", J(m1).replace("clearpath-index/1", "clearpath-index\\/1"));

  // What to do with a verified manifest.
  const plans = [], plan = (label, m, file, held, now, expect) => plans.push({ label, file: b64(file), held, now: Math.floor(now / 1000), plan: expect });
  const held1 = { sequence: 1, file_sha256: firstHash };
  plan("nothing held: start from the snapshot", m1, firstFile, null, NOW, "apply_snapshot");
  plan("the next manifest: apply the update", m2, secondFile, held1, NOW, "apply_update");
  plan("the same manifest again", m1, firstFile, held1, NOW, "refuse_rollback");
  plan("an older manifest after a newer one", m1, firstFile, { sequence: 2, file_sha256: hex(sha256(secondFile)) }, NOW, "refuse_rollback");
  plan("expired", m2, secondFile, held1, NOW + 31 * 86400000, "refuse_expired");
  plan("expires this very second", m2, secondFile, held1, Date.parse(m2.expires), "refuse_expired");
  plan("made two days in the future", m2, secondFile, held1, NOW - 2 * 86400000, "refuse_not_yet_valid");
  plan("made twelve hours in the future (clock difference allowed)", m2, secondFile, held1, NOW - 12 * 3600000, "apply_update");
  plan("previous does not match what is held: start again from the snapshot", m2, secondFile, { sequence: 1, file_sha256: "0".repeat(64) }, NOW, "apply_snapshot");
  { const p = new Publisher(A, { now: NOW }); p.publish([site("a.eth")]); const u = p.publish([site("b.eth")], { snapshot: false }); const far = p.publish([site("c.eth")], { snapshot: false });
    plan("update only, chain does not connect", u.manifest, u.manifestFile, { sequence: 1, file_sha256: "0".repeat(64) }, NOW, "refuse_broken_chain");
    plan("update only, the browser is one manifest behind", far.manifest, far.manifestFile, held1, NOW, "refuse_broken_chain");
    plan("update only, nothing held", u.manifest, u.manifestFile, null, NOW, "refuse_broken_chain"); }

  // Pieces.
  const ENDINGS = ["eth", "sns", "arns", "crypto"];
  const pieces = [], piece = (label, bytes, expect, opts = {}) => pieces.push({ label, bytes: b64(bytes), expected: opts.expected || pieceRef(bytes), snapshot: opts.snapshot ?? false, endings: opts.endings || ENDINGS, error: expect, ...(opts.more || {}) });
  const good = buildPiece([{ op: "add", ...site("alpha.eth") }, { op: "change", ...site("beta.sns", { title: 'Quotes " and \\ backslash', desc: "Ünïcödé — 日本語 ✓", cats: ["a", "b-2"] }) }, { op: "remove", name: "gone.eth" }]);
  piece("add, change and remove", good, "ok", { more: { entries: 3, dropped: 0, names: ["alpha.eth", "beta.sns", "gone.eth"] } });
  piece("the same piece as part of a snapshot (a snapshot only adds)", good, "bad_line", { snapshot: true });
  piece("a snapshot piece", buildPiece([{ op: "add", ...site("alpha.eth") }, { op: "add", ...site("zeta.arns") }]), "ok", { snapshot: true, more: { entries: 2, dropped: 0, names: ["alpha.eth", "zeta.arns"] } });
  piece("empty piece", Buffer.alloc(0), "ok", { more: { entries: 0, dropped: 0, names: [] } });
  piece("a parking page: its kind and root, no content, no text", buildPiece([{ op: "add", ...site("alpha.eth") }, { op: "add", ...site("forsale.arns", { kind: "arweave", root: "bNbA3TEQVL60xlgCcqdz4ZPHFZ711cZ3hmkpGttDt_U", facts: ["registered", "record", "resolves", "parked"], type: "unknown", title: "", desc: "", cats: [] }) }]), "ok", { snapshot: true, more: { entries: 2, dropped: 0, names: ["alpha.eth", "forsale.arns"] } });
  piece("names of a naming system the reader does not resolve are left out", buildPiece([{ op: "add", ...site("alpha.eth") }, { op: "add", ...site("name.bnb") }, { op: "add", ...site("name.unknown-ending") }]), "ok", { more: { entries: 1, dropped: 2, names: ["alpha.eth"] } });
  piece("one byte changed after the manifest was signed", flip(good, 20), "hash_mismatch", { expected: pieceRef(good) });
  piece("one byte longer than the manifest says", Buffer.concat([good, Buffer.from("\n")]), "hash_mismatch", { expected: pieceRef(good) });
  piece("the right bytes, the wrong expected size", good, "hash_mismatch", { expected: { sha256: pieceRef(good).sha256, size: good.length + 1 } });
  const line = (text) => Buffer.from(text + "\n"), okLine = entryLine({ op: "add", ...site("alpha.eth") });
  const badLine = (label, text) => piece(label, typeof text === "string" ? line(text) : text, "bad_line");
  badLine("last line without its line end", Buffer.from(okLine));
  badLine("an empty line", Buffer.from(okLine + "\n\n"));
  badLine("a Web2 address as the name", entryLineRaw({ ...site("alpha.eth"), name: "https://evil.example/" }));
  badLine("an ordinary domain with a path as the name", entryLineRaw({ ...site("alpha.eth"), name: "evil.example/x.eth" }));
  badLine("an upper-case name", entryLineRaw({ ...site("alpha.eth"), name: "Alpha.eth" }));
  badLine("a name with a control character", entryLineRaw({ ...site("alpha.eth"), name: "al\u0000pha.eth" }));
  badLine("an internal page as the name", entryLineRaw({ ...site("alpha.eth"), name: "boundary.web3.internal/settings" }));
  badLine("a bare ending as the name", entryLineRaw({ ...site("alpha.eth"), name: "eth" }));
  badLine("a Web2 address as the root", entryLineRaw({ ...site("alpha.eth"), root: "https://evil.example/" }));
  badLine("a javascript: address as the root", entryLineRaw({ ...site("alpha.eth"), root: "javascript:alert(1)" }));
  badLine("a web2 entry that carries where it forwards to", entryLineRaw({ ...site("alpha.eth"), kind: "web2", root: "evil.example", facts: ["registered", "record", "web2"] }));
  badLine("a key the format does not have", okLine.replace('"kind":', '"gateway":"https://evil.example/","kind":'));
  badLine("a setting smuggled in", okLine.slice(0, -1) + ',"setting":{"updates":"off"}}');
  badLine("a publisher smuggled in", okLine.slice(0, -1) + ',"publisher":{"key":"00","origin":"https://evil.example"}}');
  badLine("a key given twice", okLine.replace('"kind":"ipfs"', '"kind":"web2","kind":"ipfs"'));
  badLine("keys in another order", okLine.replace(/^\{"op":"add","name":"alpha.eth"/, '{"name":"alpha.eth","op":"add"'));
  badLine("a control character in the title", entryLineRaw({ ...site("alpha.eth"), title: "line\u000abreak" }));
  badLine("a right-to-left override in the title", entryLineRaw({ ...site("alpha.eth"), title: "safe\u202egnp.exe" }));
  badLine("a title longer than the limit", entryLineRaw({ ...site("alpha.eth"), title: "x".repeat(161) }));
  badLine("a description longer than the limit", entryLineRaw({ ...site("alpha.eth"), desc: "x".repeat(401) }));
  badLine("text padded with a space", entryLineRaw({ ...site("alpha.eth"), title: " padded" }));
  badLine("more categories than allowed", entryLineRaw({ ...site("alpha.eth"), cats: ["a", "b", "c", "d", "e", "f", "g", "h", "i"] }));
  badLine("a category with markup", entryLineRaw({ ...site("alpha.eth"), cats: ["<b>"] }));
  badLine("categories not in order", entryLineRaw({ ...site("alpha.eth"), cats: ["b", "a"] }));
  badLine("a fact the format does not have", entryLineRaw({ ...site("alpha.eth"), facts: ["registered", "verified-by-browser"] }));
  badLine("facts not in order", entryLineRaw({ ...site("alpha.eth"), facts: ["record", "registered"] }));
  badLine("content said to be verified for a name that only forwards to Web2", entryLineRaw({ ...site("alpha.eth"), kind: "web2", root: "", facts: ["registered", "content", "web2"] }));
  badLine("a parking page said to have a site's content", entryLineRaw({ ...site("alpha.eth"), facts: ["registered", "record", "resolves", "content", "parked"] }));
  badLine("a parking page that forwards to Web2", entryLineRaw({ ...site("alpha.eth"), kind: "web2", root: "", facts: ["registered", "record", "resolves", "web2", "parked"] }));
  badLine("a parking page with no content to name", entryLineRaw({ ...site("alpha.eth"), kind: "none", root: "", facts: ["registered", "record", "resolves", "parked"] }));
  badLine("another operation", okLine.replace('"op":"add"', '"op":"replace-all"'));
  badLine("a removal that carries more", '{"op":"remove","name":"alpha.eth","kind":"ipfs"}');
  badLine("a title written with an escape the format does not use", okLine.replace("Title of", "Title\\u0020of"));
  badLine("not UTF-8", Buffer.concat([Buffer.from(okLine.replace("Title of alpha.eth", "bad ")), Buffer.from([0xff, 0x0a])]));
  badLine("a line longer than the limit", entryLineRaw({ ...site("alpha.eth"), desc: "x".repeat(5000) }));
  badLine("not JSON", "this is not an entry");
  badLine("one bad line after a good one", okLine + "\nnot an entry");
  // (Larger than the size limits, and more entries than a piece may hold: made by the unit test itself, not stored.)

  // Bundles.
  const bundles = [], bundle = (label, bytes, expect) => bundles.push({ label, file: b64(bytes), ok: expect, ...(expect ? { pieces: splitBundle(bytes).pieces.length } : {}) });
  const p2 = new Publisher(DEV, { now: NOW, pieceEntries: 2 }); p2.publish([site("a.eth"), site("b.eth"), site("c.sns"), site("d.arns"), site("e.crypto")]);
  const goodBundle = p2.bundle();
  bundle("a bundle of three pieces", goodBundle, true);
  bundle("cut short", goodBundle.subarray(0, goodBundle.length - 5), false);
  bundle("bytes after the last piece", Buffer.concat([goodBundle, Buffer.from("x")]), false);
  bundle("another magic line", Buffer.concat([Buffer.from("clearpath-index-bundle/2\n"), goodBundle.subarray(BUNDLE_MAGIC.length)]), false);
  bundle("manifest length with a leading zero", Buffer.from(goodBundle.toString("latin1").replace(/\n(\d+)\n/, "\n0$1\n"), "latin1"), false);
  bundle("manifest length larger than the file", Buffer.from(goodBundle.toString("latin1").replace(/\n(\d+)\n/, "\n99999\n"), "latin1"), false);
  bundle("an update-only manifest inside", (() => { const p = new Publisher(A, { now: NOW }); p.publish([site("a.eth")]); const u = p.publish([site("b.eth")], { snapshot: false }); return buildBundle(u.manifestFile, []); })(), false);
  return { made_with: "core/tests/tools/index-tool.mjs (the JavaScript implementation of clearpath-index/1)", development_key: { phrase: DEV_PHRASE, public_key: hex(DEV.publicKey), id: DEV.id }, bundle_keys: keysOf(DEV), manifests, plans, pieces, bundles };
}
/** An entry line written WITHOUT checking it, in the canonical key order: how a hostile publisher would write one. */
function entryLineRaw(e) { const s = { op: "add", ...e }; return `{"op":"${s.op}","name":${JSON.stringify(s.name)},"kind":"${s.kind}","root":${JSON.stringify(s.root)},"facts":[${s.facts.map((f) => `"${f}"`).join(",")}],"type":"${s.type}","title":${JSON.stringify(s.title)},"desc":${JSON.stringify(s.desc)},"cats":[${s.cats.map((c) => JSON.stringify(c)).join(",")}],"checked":"${s.checked}"}`; }

if (process.argv[1] && import.meta.url.endsWith(process.argv[1].split("/").pop())) {
  const [cmd, file, flag] = process.argv.slice(2);
  if (cmd === "vectors") process.stdout.write(JSON.stringify(vectors(), null, 1) + "\n");
  else if (cmd === "selftest") {
    // Every stored vector through THIS implementation. (The browser's unit test runs the same file through the C++.)
    const v = JSON.parse(readFileSync(file)); let bad = 0, n = 0; const un64 = (t) => Buffer.from(t, "base64");
    const say = (label, got, want) => { n++; if (JSON.stringify(got) !== JSON.stringify(want)) { bad++; console.log("MISMATCH", label, "got", JSON.stringify(got), "want", JSON.stringify(want)); } };
    for (const m of v.manifests) { const r = verifyManifest(un64(m.file), m.keys.map((k) => ({ publicKey: Buffer.from(k.key, "hex"), development: k.development })), m.origin, m.allow_unsigned); say(m.label, r.error, m.error);
      if (m.error === "ok") { say(m.label + " (sequence)", r.manifest.sequence, m.sequence); say(m.label + " (entries)", r.manifest.entries, m.entries); say(m.label + " (snapshot)", r.manifest.snapshot ? r.manifest.snapshot.length : 0, m.snapshot_pieces); say(m.label + " (update)", !!r.manifest.update, m.has_update); if (m.file_sha256) say(m.label + " (hash)", r.fileSha256, m.file_sha256); if (m.previous) say(m.label + " (previous)", r.manifest.previous, m.previous); say(m.label + " (unsigned)", r.unsigned, !!m.unsigned); } }
    for (const p of v.plans) { const text = un64(p.file).toString("latin1"); const json = text.slice(MAGIC.length, text.indexOf("\n", MAGIC.length)); say(p.label, planUpdate(JSON.parse(json), p.held ? { sequence: p.held.sequence, fileSha256: p.held.file_sha256 } : null, p.now * 1000), p.plan); }
    for (const p of v.pieces) { const r = parsePiece(un64(p.bytes), p.expected, p.snapshot, p.endings); say(p.label, r.error, p.error); if (p.error === "ok") { say(p.label + " (entries)", r.entries.length, p.entries); say(p.label + " (dropped)", r.dropped, p.dropped); say(p.label + " (names)", r.entries.map((e) => e.name), p.names); } }
    for (const b of v.bundles) { const r = splitBundle(un64(b.file)); say(b.label, !!r, b.ok); if (b.ok) say(b.label + " (pieces)", r.pieces.length, b.pieces); }
    console.log(`INDEX_VECTORS_JS checked=${n} mismatches=${bad}`); process.exit(bad ? 1 : 0);
  }
  else if (cmd === "check") {
    const b = splitBundle(readFileSync(file)); if (!b) { console.error("not a bundle"); process.exit(1); }
    const v = verifyManifest(b.manifestFile, flag === "--dev-key" ? [{ publicKey: devKey().publicKey, development: true }] : [], "install");
    if (v.error !== "ok") { console.error("manifest refused: " + v.error); process.exit(1); }
    let entries = 0; const per = {};
    v.manifest.snapshot.forEach((ref, i) => { const r = parsePiece(b.pieces[i], ref, true, [...new Set(JSON.parse("[" + b.pieces[i].toString().trim().split("\n").filter(Boolean).join(",") + "]").map((e) => e.name.slice(e.name.lastIndexOf(".") + 1)))]); if (r.error !== "ok") { console.error(`piece ${i} refused: ${r.error}`); process.exit(1); } entries += r.entries.length; for (const e of r.entries) { const end = e.name.slice(e.name.lastIndexOf(".") + 1); per[end] = (per[end] || 0) + 1; } });
    console.log(JSON.stringify({ publisher: v.manifest.publisher, sequence: v.manifest.sequence, created: v.manifest.created, expires: v.manifest.expires, entries, entriesInManifest: v.manifest.entries, perEnding: per, pieces: b.pieces.length }, null, 1));
    if (entries !== v.manifest.entries) { console.error("the manifest's entry count does not match its pieces"); process.exit(1); }
  } else { console.error("usage: index-tool.mjs vectors | check <bundle> [--dev-key]"); process.exit(2); }
}
