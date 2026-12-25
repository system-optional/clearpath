#!/usr/bin/env node
// Extension mirror tool.
//   extension-mirror.mjs keygen <key.pem>          a new Ed25519 mirror key (keep it OUTSIDE the project)
//   extension-mirror.mjs build <out dir> --key <key.pem> --sequence <n> [--previous <old index>] [--days <n>]
//                              [--created <UTC>] <file.crx> ...
//       reads each CRX3 file's extension id (from its signed header) and version (from its manifest.json), copies it
//       to <out dir>/<sha256>.crx and writes the signed <out dir>/index. It never decides whether a file is authentic:
//       the browser does that from the file itself and ClearPath's own publisher list.
//   extension-mirror.mjs id <key.pem>              the mirror id (fingerprint) of a key
import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";

export const MAGIC = "clearpath-extension-mirror/1\n";
export const DOMAIN = "clearpath-extension-mirror-v1\n";
const sha256 = (data) => crypto.createHash("sha256").update(data).digest("hex");
const publicHex = (key) => crypto.createPublicKey(key).export({ format: "der", type: "spki" }).subarray(12).toString("hex");
export const mirrorId = (key) => sha256(Buffer.from(publicHex(key), "hex"));
export const timestamp = (date) => new Date(date).toISOString().replace(/\.\d{3}Z$/, "Z");

// ---- CRX3: the id from the signed header, the manifest from the zip -------------------------------------------------
function varint(buf, pos) { let v = 0, s = 0; for (;;) { const b = buf[pos++]; v += (b & 0x7f) * 2 ** s; if (!(b & 0x80)) return [v, pos]; s += 7; } }
function fields(buf) {
  const out = []; let pos = 0;
  while (pos < buf.length) {
    let key; [key, pos] = varint(buf, pos); const no = Math.floor(key / 8), wire = key & 7;
    if (wire === 2) { let len; [len, pos] = varint(buf, pos); out.push([no, buf.subarray(pos, pos + len)]); pos += len; }
    else if (wire === 0) { let v; [v, pos] = varint(buf, pos); out.push([no, v]); }
    else throw new Error("unexpected protobuf wire type " + wire);
  }
  return out;
}
export function readCrx(bytes) {
  if (bytes.subarray(0, 4).toString("latin1") !== "Cr24" || bytes.readUInt32LE(4) !== 3) throw new Error("not a CRX3 file");
  const headerSize = bytes.readUInt32LE(8);
  const header = bytes.subarray(12, 12 + headerSize);
  const signed = fields(header).find(([no]) => no === 10000);
  if (!signed) throw new Error("CRX3 header without signed data");
  const crxId = fields(signed[1]).find(([no]) => no === 1);
  if (!crxId || crxId[1].length !== 16) throw new Error("CRX3 signed data without an id");
  const id = [...crxId[1].toString("hex")].map((c) => String.fromCharCode(97 + parseInt(c, 16))).join("");
  const zip = bytes.subarray(12 + headerSize);
  const manifest = JSON.parse(zipEntry(zip, "manifest.json").toString("utf8"));
  return { id, version: manifest.version, name: manifest.name };
}
function zipEntry(zip, wanted) {
  let eocd = zip.length - 22;
  while (eocd >= 0 && zip.readUInt32LE(eocd) !== 0x06054b50) eocd--;
  if (eocd < 0) throw new Error("no zip directory");
  const count = zip.readUInt16LE(eocd + 10); let pos = zip.readUInt32LE(eocd + 16);
  for (let i = 0; i < count; i++) {
    const method = zip.readUInt16LE(pos + 10), csize = zip.readUInt32LE(pos + 20), nlen = zip.readUInt16LE(pos + 28),
      elen = zip.readUInt16LE(pos + 30), clen = zip.readUInt16LE(pos + 32), local = zip.readUInt32LE(pos + 42);
    const name = zip.subarray(pos + 46, pos + 46 + nlen).toString("utf8");
    pos += 46 + nlen + elen + clen;
    if (name !== wanted) continue;
    const start = local + 30 + zip.readUInt16LE(local + 26) + zip.readUInt16LE(local + 28);
    const data = zip.subarray(start, start + csize);
    return method === 8 ? zlib.inflateRawSync(data) : data;
  }
  throw new Error(`no ${wanted} in the zip`);
}

// ---- the index -----------------------------------------------------------------------------------------------------
const versionParts = (v) => v.split(".").map(Number);
const versionLess = (a, b) => { const x = versionParts(a), y = versionParts(b); for (let i = 0; i < Math.max(x.length, y.length); i++) { const d = (x[i] || 0) - (y[i] || 0); if (d) return d < 0; } return false; };
export function indexJson({ mirror, sequence, created, expires, previous = "", files }) {
  const sorted = [...files].sort((a, b) => (a.extension < b.extension ? -1 : a.extension > b.extension ? 1 : versionLess(a.version, b.version) ? -1 : 1));
  return `{"format":"clearpath-extension-mirror/1","role":"extension-mirror","mirror":"${mirror}","sequence":"${sequence}",` +
    `"created":"${created}","expires":"${expires}","previous":"${previous}","files":[` +
    sorted.map((f) => `{"extension":"${f.extension}","version":"${f.version}","sha256":"${f.sha256}","bytes":"${f.bytes}"}`).join(",") + "]}";
}
export function signIndex(json, key) {
  const signature = crypto.sign(null, Buffer.from(DOMAIN + json, "utf8"), key).toString("base64");
  return Buffer.from(`${MAGIC}${json}\ned25519 ${mirrorId(key)} ${signature}\n`, "utf8");
}
/** Builds a mirror folder: the files under their hashes and the signed index. Returns the index bytes. */
export function buildMirror(outDir, key, crxFiles, { sequence, previous = null, days = 7, created = new Date() }) {
  fs.mkdirSync(outDir, { recursive: true });
  const files = crxFiles.map((file) => {
    const bytes = fs.readFileSync(file);
    const { id, version } = readCrx(bytes);
    const hash = sha256(bytes);
    fs.writeFileSync(path.join(outDir, `${hash}.crx`), bytes);
    return { extension: id, version, sha256: hash, bytes: bytes.length };
  });
  const json = indexJson({ mirror: mirrorId(key), sequence, created: timestamp(created), expires: timestamp(new Date(created).getTime() + days * 86400000),
    previous: previous ? sha256(previous) : "", files });
  const index = signIndex(json, key);
  fs.writeFileSync(path.join(outDir, "index"), index);
  return index;
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const [cmd, ...args] = process.argv.slice(2);
  const opt = (name) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : undefined; };
  if (cmd === "keygen") {
    const { privateKey } = crypto.generateKeyPairSync("ed25519");
    fs.writeFileSync(args[0], privateKey.export({ format: "pem", type: "pkcs8" }), { mode: 0o600 });
    console.log(`mirror id ${mirrorId(privateKey)}`);
  } else if (cmd === "id") {
    console.log(mirrorId(crypto.createPrivateKey(fs.readFileSync(args[0]))));
  } else if (cmd === "build") {
    const key = crypto.createPrivateKey(fs.readFileSync(opt("--key")));
    const sequence = Number(opt("--sequence"));
    if (!Number.isSafeInteger(sequence) || sequence < 1) throw new Error("--sequence <n>, n >= 1");
    const crx = args.slice(1).filter((a, i, all) => !a.startsWith("--") && !(all[i - 1] || "").startsWith("--"));
    const previous = opt("--previous") ? fs.readFileSync(opt("--previous")) : null;
    const index = buildMirror(args[0], key, crx, { sequence, previous, days: Number(opt("--days") || 7), created: opt("--created") || new Date() });
    process.stdout.write(index.toString("utf8").split("\n")[1] + "\n");
  } else {
    console.error("usage: extension-mirror.mjs keygen <key.pem> | id <key.pem> | build <out dir> --key <key.pem> --sequence <n> [--previous <old index>] [--days <n>] <file.crx> ...");
    process.exit(2);
  }
}
