#!/usr/bin/env node
// Protection ruleset builder. Offline and deterministic, except for "fetch".
//
//   node rules.mjs fetch              download the public lists named in sources.json -> sources/, sources.lock.json
//   node rules.mjs build [serial]     sources/ + sources.lock.json -> dist/ruleset.head, dist/ruleset.payload, dist/BUILD_REPORT.json
//   node rules.mjs sign --dev         dist/ruleset.head + payload -> dist/clearpath-rules.cprs, signed with the PUBLIC development key
//   node rules.mjs sign --key <pem>   the same with a private key kept outside the project (release signing; not used yet)
//   node rules.mjs manifest --key <pem> --sequence <n> [--previous <manifest>] <rules.cprs> [classification.cprs]
//                                     a protection data manifest -> dist/publish/: manifest and
//                                     the files named by hash; the PUBLIC development key is refused
//   node rules.mjs verify <file>      checks a .cprs file the way the browser does (structure, signature, hashes)
//   node rules.mjs inspect <file>     prints the signed description
//
// "fetch" is the only step that uses the network. It downloads generic public files; it sends nothing about anybody's
// browsing. "build" reads only local files and the same inputs always give the same bytes. "sign" is a separate step so
// that a person can look at dist/BUILD_REPORT.json before anything is signed.
//
// No dependency outside Node's standard library.
import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

const HERE = path.dirname(fileURLToPath(import.meta.url));
export const MAGIC = "CLEARPATH-RULESET 1\n";
export const MAX_RULE_BYTES = 4096;
export const DEV_KEY_ID = "clearpath-dev-1";
export const DEV_PHRASE = "ClearPath protection ruleset DEVELOPMENT key 1 - public, not secret, never for release";
const PKCS8_ED25519 = Buffer.from("302e020100300506032b657004220420", "hex");

export const sha256 = (data) => crypto.createHash("sha256").update(data).digest("hex");
export function keyFromPhrase(phrase) {
  const seed = crypto.createHash("sha256").update(phrase).digest();
  return crypto.createPrivateKey({ key: Buffer.concat([PKCS8_ED25519, seed]), format: "der", type: "pkcs8" });
}
export const devKey = () => keyFromPhrase(DEV_PHRASE);
export const publicKeyHex = (privateKey) => crypto.createPublicKey(privateKey).export({ format: "der", type: "spki" }).subarray(12).toString("hex");

// ---- assembling a file (also used by the tests to make fixtures) -----------------------------------------------------
// sections: [{id, kind, title, source_url, license, source_version, source_sha256, text}]
export function assemble({ sections, rulesVersion, created, channel = "development" }) {
  const payload = Buffer.concat(sections.map((s) => Buffer.from(s.text, "utf8")));
  const metadata = {
    format: 1,
    rules_version: rulesVersion,
    created,
    channel,
    payload_sha256: sha256(payload),
    payload_bytes: payload.length,
    sections: sections.map((s) => ({
      id: s.id, kind: s.kind, title: s.title, source_url: s.source_url, license: s.license,
      source_version: s.source_version, source_sha256: s.source_sha256,
      rules: s.text.split("\n").filter((l) => l.length > 0).length,
      bytes: Buffer.byteLength(s.text, "utf8"), sha256: sha256(Buffer.from(s.text, "utf8")),
    })),
  };
  return { head: Buffer.from(MAGIC + JSON.stringify(metadata) + "\n", "utf8"), payload, metadata };
}
export function sign(head, payload, privateKey, keyId) {
  const signature = crypto.sign(null, head, privateKey).toString("base64");
  return Buffer.concat([head, Buffer.from(`ed25519 ${keyId} ${signature}\n`), payload]);
}

// ---- protection data updates: the data manifest ---------------------------------------------
// One spelling; its own signature domain; the role "protection-data"; files
// named by hash. The browser checks it in components/web3_protection/data_manifest.cc.
export const DATA_MAGIC = "clearpath-data-manifest/1\n";
export const DATA_DOMAIN = "clearpath-data-manifest-v1\n";
// The publisher id: lower-case hex SHA-256 of the 32-byte Ed25519 public key.
export const publisherId = (publicHex) => sha256(Buffer.from(publicHex, "hex"));
export const timestamp = (date) => new Date(date).toISOString().replace(/\.\d{3}Z$/, "Z");
export function dataManifestJson({ publisher, sequence, created, expires, previous = "", items }) {
  return `{"format":"clearpath-data-manifest/1","role":"protection-data","publisher":"${publisher}","sequence":"${sequence}",` +
    `"created":"${created}","expires":"${expires}","previous":"${previous}","items":[` +
    items.map((i) => `{"kind":"${i.kind}","sha256":"${i.sha256}","bytes":"${i.bytes}","version":"${i.version}"` +
      (i.ipfs ? `,"ipfs":"${i.ipfs}"` : "") + (i.arweave ? `,"arweave":"${i.arweave}"` : "") + "}").join(",") + "]}";
}
// The content ids an item may name (same spelling rule as the browser: data_manifest.cc IsDataIpfsCid /
// IsDataArweaveId). ipfs = the CID of a DIRECTORY that holds the file as "<sha256>.cprs"; arweave = the id of the
// data item whose data is the file.
export const isDataIpfsCid = (t) => /^b[a-z2-7]{50,120}$/.test(t) || /^Qm[1-9A-HJ-NP-Za-km-z]{44}$/.test(t);
export const isDataArweaveId = (t) => /^[A-Za-z0-9_-]{43}$/.test(t);
export function signDataManifest(json, privateKey, publisher) {
  const signature = crypto.sign(null, Buffer.from(DATA_DOMAIN + json, "utf8"), privateKey).toString("base64");
  return Buffer.from(`${DATA_MAGIC}${json}\ned25519 ${publisher} ${signature}\n`, "utf8");
}
// A rules file for a data publisher: release channel, signed with the publisher's own key under its publisher id.
export function publisherRuleset({ sections, rulesVersion, created, privateKey }) {
  const id = publisherId(publicKeyHex(privateKey));
  const { head, payload } = assemble({ sections, rulesVersion, created, channel: "release" });
  return sign(head, payload, privateKey, id);
}
// The sections of a .cprs file as {id, kind, ..., text} (to build a new version from an old one).
export function sectionsOf(file) {
  const result = verify(file);
  const text = file.toString("latin1");
  const sigEnd = text.indexOf("\n", text.indexOf("\n", MAGIC.length) + 1);
  const metadata = JSON.parse(file.subarray(MAGIC.length, text.indexOf("\n", MAGIC.length)).toString("utf8"));
  const payload = file.subarray(sigEnd + 1);
  let offset = 0;
  return { error: result.error, metadata, sections: metadata.sections.map((s) => { const t = payload.subarray(offset, offset + s.bytes).toString("utf8"); offset += s.bytes; return { ...s, text: t }; }) };
}

// "stage <rules.cprs> [classification.cprs]" copies the files, named by their SHA-256, into
// dist/publish/content/ - the directory to add to IPFS (one directory CID for all files) before "manifest --ipfs".
function cmdStage(args) {
  const out = path.join(HERE, "dist", "publish", "content");
  fs.mkdirSync(out, { recursive: true });
  for (const f of args) { const bytes = fs.readFileSync(f); fs.copyFileSync(f, path.join(out, `${sha256(bytes)}.cprs`)); }
  console.log(`dist/publish/content/: ${args.length} file(s) named by hash; add this directory to IPFS (CIDv1) and pass its CID as --ipfs`);
}

function cmdManifest(args) {
  // manifest --key <pem> --sequence <n> [--previous <manifest file>] [--days <n>] [--ipfs <dir cid>]
  //          [--arweave <id>[,<id>]] <rules.cprs> [classification.cprs]
  const opt = (name) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : undefined; };
  if (args.includes("--dev")) throw new Error("a data manifest is never signed with the PUBLIC development key: the browser refuses it");
  const pem = opt("--key"), sequence = Number(opt("--sequence"));
  if (!pem || !Number.isSafeInteger(sequence) || sequence < 1) throw new Error("usage: manifest --key <private key PEM outside the project> --sequence <n> [--previous <manifest>] [--days <n>] <rules.cprs> [classification.cprs]");
  const privateKey = crypto.createPrivateKey(fs.readFileSync(pem));
  const publisher = publisherId(publicKeyHex(privateKey));
  const files = args.filter((a, i) => !a.startsWith("--") && !(i > 0 && args[i - 1].startsWith("--")));
  const items = files.map((f, n) => {
    const bytes = fs.readFileSync(f);
    const checked = verify(bytes, { [publisher]: publicKeyHex(privateKey) });
    if (checked.error) throw new Error(`${f}: ${checked.error} (a data publisher's file must be signed with its own key under its publisher id)`);
    return { kind: n === 0 ? "rules" : "classification", sha256: sha256(bytes), bytes: bytes.length, version: checked.metadata.rules_version, file: f };
  });
  // Where the same files are kept content-addressed (optional).
  const ipfs = opt("--ipfs") || "", arweave = (opt("--arweave") || "").split(",");
  if (ipfs && !isDataIpfsCid(ipfs)) throw new Error("--ipfs must be a directory CID (CIDv1 base32 b..., or CIDv0 Qm...)");
  items.forEach((item, n) => {
    item.ipfs = ipfs;
    item.arweave = arweave[n] || "";
    if (item.arweave && !isDataArweaveId(item.arweave)) throw new Error(`--arweave: "${item.arweave}" is not an Arweave id (43 characters)`);
  });
  const previous = opt("--previous") ? sha256(fs.readFileSync(opt("--previous"))) : "";
  const now = Date.now(), days = Number(opt("--days") || 30);
  const json = dataManifestJson({ publisher, sequence, created: timestamp(now), expires: timestamp(now + days * 86400000), previous, items });
  const out = path.join(HERE, "dist", "publish");
  fs.mkdirSync(out, { recursive: true });
  fs.writeFileSync(path.join(out, "manifest"), signDataManifest(json, privateKey, publisher));
  for (const item of items) fs.copyFileSync(item.file, path.join(out, `${item.sha256}.cprs`));
  console.log(`dist/publish/: manifest (publisher ${publisher}, sequence ${sequence}) and ${items.length} file(s) named by hash`);
}

// ---- the same checks the browser makes (components/web3_protection/ruleset.cc), for the tool's own "verify" ----------
export function verify(file, keys = { [DEV_KEY_ID]: publicKeyHex(devKey()) }) {
  const text = file.toString("latin1");
  if (!text.startsWith(MAGIC)) return { error: "not-a-ruleset" };
  const metaEnd = text.indexOf("\n", MAGIC.length);
  const sigEnd = metaEnd < 0 ? -1 : text.indexOf("\n", metaEnd + 1);
  if (sigEnd < 0) return { error: "bad-structure" };
  const parts = text.slice(metaEnd + 1, sigEnd).split(" ");
  if (parts.length !== 3 || parts[0] !== "ed25519") return { error: "unsigned" };
  const pub = keys[parts[1]];
  if (!pub) return { error: "unknown-key" };
  const publicKey = crypto.createPublicKey({ key: Buffer.concat([Buffer.from("302a300506032b6570032100", "hex"), Buffer.from(pub, "hex")]), format: "der", type: "spki" });
  if (!crypto.verify(null, file.subarray(0, metaEnd + 1), publicKey, Buffer.from(parts[2], "base64"))) return { error: "bad-signature" };
  let metadata;
  try { metadata = JSON.parse(file.subarray(MAGIC.length, metaEnd).toString("utf8")); } catch { return { error: "bad-metadata" }; }
  const payload = file.subarray(sigEnd + 1);
  if (payload.length !== metadata.payload_bytes) return { error: "payload-size-mismatch" };
  if (sha256(payload) !== metadata.payload_sha256) return { error: "payload-hash-mismatch" };
  let offset = 0;
  for (const s of metadata.sections) {
    const part = payload.subarray(offset, offset + s.bytes);
    if (part.length !== s.bytes || sha256(part) !== s.sha256) return { error: "section-mismatch" };
    offset += s.bytes;
  }
  if (offset !== payload.length) return { error: "section-mismatch" };
  return { error: null, metadata, keyId: parts[1] };
}

// ---- turning public lists into rules ---------------------------------------------------------------------------------
// Options that change a page or a request instead of stopping a request. Only request-stopping rules
// are used; these rules are left out, and counted.
// "csp" and "removeparam" are KEPT (the engine applies them to the requests it sees), and so
// is plain element hiding ("##" / "#@#"). Also KEPT, as far as the engine in this browser (adblock-rust
// 0.13) supports them: scriptlets "+js(...)" naming a scriptlet ClearPath ships (scriptlets/manifest.json; never generic:
// the engine refuses "##+js" without a site), procedural filters ("#?#", ":has-text()", ":upward()", ":matches-css()",
// ":min-text-length()", ":xpath()", ...; site-specific only) and actions (":style()", ":remove()", ":remove-attr()",
// ":remove-class()", "{ remove: true; }"; site-specific only). Still left out, counted, because this engine cannot use
// them: HTML filtering ("##^", "$$"), AdGuard syntax ("#$#", "#%#"), the operators ":-abp-properties()", ":if()",
// ":if-not()", ":matches-property()", ":nth-ancestor()", ":properties()", ":subject()", and the other rewriting options.
// "redirect" / "redirect-rule" are KEPT when every resource they name is one of the stub
// resources ClearPath builds into the browser (resources/manifest.json); otherwise left out as before.
const REDIRECT_OPTIONS = ["redirect", "redirect-rule"];
export const stubResourceManifest = () => JSON.parse(fs.readFileSync(path.join(HERE, "resources", "manifest.json"), "utf8")).resources;
export const stubResourceNames = () => new Set(stubResourceManifest().flatMap((r) => [r.name, ...r.aliases]));
// The scriptlet resources (uBlock Origin's, scriptlets/manifest.json).
export const scriptletManifest = () => JSON.parse(fs.readFileSync(path.join(HERE, "scriptlets", "manifest.json"), "utf8")).resources;
// Names a "+js(<name>, ...)" may use: the injectable scriptlets (not the ".fn" helpers), with and without ".js".
export const scriptletNames = () => new Set(scriptletManifest().filter((r) => !r.name.endsWith(".fn"))
  .flatMap((r) => [r.name, ...r.aliases]).flatMap((n) => [n, n.replace(/\.js$/, "")]));
// The stub resources and the scriptlets in adblock-rust's resources.json form (what the browser gives the engine).
export function stubResourcesJson() {
  const stubs = stubResourceManifest().map((r) => ({ name: r.name, aliases: r.aliases, kind: { mime: r.mime }, content: fs.readFileSync(path.join(HERE, "resources", r.file)).toString("base64") }));
  const scriptlets = scriptletManifest().map((r) => {
    const content = fs.readFileSync(path.join(HERE, "scriptlets", r.file));
    if (sha256(content) !== r.sha256) throw new Error(`scriptlets/${r.file} differs from its reviewed sha256 in scriptlets/manifest.json`);
    return { name: r.name, aliases: r.aliases, kind: { mime: r.mime }, content: content.toString("base64"), ...(r.dependencies.length ? { dependencies: r.dependencies } : {}) };
  });
  return JSON.stringify([...stubs, ...scriptlets]);
}
const REWRITING_OPTIONS = ["rewrite", "replace", "uritransform", "urltransform", "header", "permissions", "cookie", "hls", "jsonprune", "removeheader", "inline-script", "inline-font", "empty", "mp4"];
// Plain element hiding: "domains##selector" or "domains#@#selector".
export const ELEMENT_HIDING = /^[^#]*#@?#[^+?$%^]/;
// What adblock-rust 0.13 (src/filters/cosmetic.rs) parses besides plain element hiding, and what it refuses.
const COSMETIC_RULE = /^([^#]*)#(@?)([?$%]?)#(.*)$/;
const PROCEDURAL_OPERATOR = /:(has-text|matches-attr|matches-css|matches-css-before|matches-css-after|matches-path|min-text-length|upward|xpath|-abp-contains|-abp-has|contains)\(/;
const ACTION = /:(style|remove|remove-attr|remove-class)\([^]*\)$|\{\s*remove\s*:\s*true\s*;?\s*\}$|\{[^{}]*\}$/;
const ENGINE_UNSUPPORTED_OPERATOR = /:(-abp-properties|if|if-not|matches-property|nth-ancestor|properties|subject)\(/;
// The cosmetic part of a line, classified the way the engine treats it.
export function classifyCosmetic(line) {
  const m = COSMETIC_RULE.exec(line);
  if (!m) return null;
  const [, domains, , marker, body] = m;
  const sited = domains.split(",").some((d) => d && !d.startsWith("~"));
  if (marker === "$" || marker === "%") return { keep: false, why: "adguard_syntax" };
  if (body.startsWith("^")) return { keep: false, why: "html_filter" };
  if (body.startsWith("+js(")) return { keep: sited, why: sited ? "scriptlet" : "generic_scriptlet", name: (/^\+js\(\s*([^,)\s]+)/.exec(body) || [])[1] };
  if (ENGINE_UNSUPPORTED_OPERATOR.test(body) || (marker !== "?" && /:(-abp-contains|-abp-has|contains)\(/.test(body))) return { keep: false, why: "engine_unsupported_operator" };
  const procedural = marker === "?" ? PROCEDURAL_OPERATOR.test(body) : /:(has-text|matches-attr|matches-css|matches-css-before|matches-css-after|matches-path|min-text-length|upward|xpath)\(/.test(body);
  const action = ACTION.test(body);
  if ((procedural || action) && !sited) return { keep: false, why: "generic_procedural" };
  if (procedural || action) return { keep: true, why: "procedural" };
  return { keep: true, why: "element_hiding" };
}

// ClearPath does not ship rules about the engine maker's own websites (they only block or allow requests to
// sites ClearPath never contacts). A rule that names one of these hosts is dropped; a host named only as one entry in
// a "domain=" list or a cosmetic domain list is removed from that list and the rule is kept for the other sites.
const ENGINE_MAKER_HOST = /(^|\.)(brave\.com|brave\.app|brave\.software|bravesoftware\.com)$/i;
const ENGINE_MAKER_URL = /https?:\/\/([a-z0-9-]+\.)*(brave\.com|brave\.app|brave\.software|bravesoftware\.com)(?![a-z0-9-])/i;
const isEngineMakerHost = (h) => ENGINE_MAKER_HOST.test(h.replace(/^~/, ""));
// Returns the line to keep (possibly with the host removed from a domain list), or null to drop it.
export function withoutEngineMakerHosts(line) {
  const isRegex = line.startsWith("/") && line.endsWith("/");
  const cos = /^([^#]*)(#@?[?$%]?#)(.*)$/.exec(line);
  if (cos && !line.startsWith("||") && !line.startsWith("@@") && !line.startsWith("/")) {
    const [, domains, marker, body] = cos;
    if (ENGINE_MAKER_URL.test(body)) return null;
    if (!domains) return line;
    const all = domains.split(",");
    const kept = all.filter((d) => !isEngineMakerHost(d));
    if (kept.length === all.length) return line;
    if (!kept.some((d) => d && !d.startsWith("~"))) return null;
    return kept.join(",") + marker + body;
  }
  if (isRegex) return line;
  const dollar = line.lastIndexOf("$");
  const pattern = dollar > 0 ? line.slice(0, dollar) : line;
  const m = /^(?:@@)?(?:\|\|?)?(?:[a-z][a-z0-9+.-]*:\/\/)?([a-z0-9.-]+)(?=[\/^$:*?|]|$)/i.exec(pattern);
  if (m && isEngineMakerHost(m[1])) return null;
  if (dollar > 0) {
    const options = line.slice(dollar + 1).split(",");
    let changed = false;
    const out = [];
    for (const o of options) {
      if (/^domain=/i.test(o)) {
        const names = o.slice(7).split("|");
        const kept = names.filter((n) => !isEngineMakerHost(n));
        if (kept.length !== names.length) {
          changed = true;
          if (!kept.some((n) => !n.startsWith("~"))) {
            // only exclusions were named: keep the rule with the remaining exclusions, or without the option if none
            if (kept.length) out.push("domain=" + kept.join("|"));
            else if (names.every((n) => n.startsWith("~"))) { /* option disappears */ }
            else return null;
          } else out.push("domain=" + kept.join("|"));
          continue;
        }
      }
      out.push(o);
    }
    if (changed) return pattern + (out.length ? "$" + out.join(",") : "");
  }
  return line;
}

export function normalizeAdblockList(text, resources = stubResourceNames(), scriptlets = scriptletNames()) {
  const dropped = { comment: 0, cosmetic: 0, html_filter: 0, adguard_syntax: 0, engine_unsupported_operator: 0, generic_procedural: 0, generic_scriptlet: 0, scriptlet_not_shipped: 0, rewriting: 0, redirect_unknown_resource: 0, popup: 0, too_long: 0, not_text: 0, duplicate: 0, engine_maker_host: 0, owner_identifier: 0 };
  let elementHiding = 0, redirects = 0, scriptletRules = 0, procedural = 0;
  const seen = new Set();
  const rules = [];
  for (let line of text.split(/\r?\n/)) {
    line = line.trim();
    if (!line || line.startsWith("!") || line.startsWith("[")) { if (line) dropped.comment++; continue; }
    { const kept = withoutEngineMakerHosts(line); if (kept === null) { dropped.engine_maker_host++; continue; } line = kept; }
    if (namesOwnerIdentifier(line)) { dropped.owner_identifier++; continue; }
    const looksCosmetic = /#@?[?$%]?#/.test(line);
    const cosmetic = looksCosmetic ? classifyCosmetic(line) : null;
    if (looksCosmetic && !cosmetic) { dropped.cosmetic++; continue; }
    if (cosmetic) {
      if (!cosmetic.keep) { dropped[cosmetic.why]++; continue; }
      if (cosmetic.why === "scriptlet" && !scriptlets.has(cosmetic.name)) { dropped.scriptlet_not_shipped++; continue; }
      if (Buffer.byteLength(line, "utf8") > MAX_RULE_BYTES || /[\u0000-\u001f]/.test(line)) { dropped.too_long++; continue; }
      if (seen.has(line)) { dropped.duplicate++; continue; }
      seen.add(line); rules.push(line);
      if (cosmetic.why === "scriptlet") scriptletRules++; else if (cosmetic.why === "procedural") procedural++; else elementHiding++;
      continue;
    }
    if (line.includes("$$")) { dropped.html_filter++; continue; }
    if (line.includes("�") || /[\u0000-\u001f]/.test(line)) { dropped.not_text++; continue; }
    if (Buffer.byteLength(line, "utf8") > MAX_RULE_BYTES) { dropped.too_long++; continue; }
    const dollar = line.lastIndexOf("$");
    const isRegex = line.startsWith("/") && line.endsWith("/");
    if (dollar > 0 && !isRegex) {
      const raw = line.slice(dollar + 1).split(",");
      const options = raw.map((o) => o.replace(/^~/, "").split("=")[0].toLowerCase());
      if (options.some((o) => REWRITING_OPTIONS.includes(o))) { dropped.rewriting++; continue; }
      const named = raw.filter((o) => REDIRECT_OPTIONS.includes(o.split("=")[0].toLowerCase()) && o.includes("=")).map((o) => o.slice(o.indexOf("=") + 1).replace(/:\d+$/, ""));
      if (named.some((n) => !resources.has(n))) { dropped.redirect_unknown_resource++; continue; }
      if (options.some((o) => REDIRECT_OPTIONS.includes(o))) redirects++;
      // The engine cannot act on "popup" (it sees requests, not windows) and would discard the rule.
      if (options.includes("popup")) { dropped.popup++; continue; }
    }
    if (seen.has(line)) { dropped.duplicate++; continue; }
    seen.add(line);
    rules.push(line);
  }
  return { text: rules.join("\n") + "\n", rules: rules.length, dropped, element_hiding: elementHiding, redirects, scriptlets: scriptletRules, procedural };
}

// The shipped list must not carry the maintainers' own identifiers (host names of their machines): they
// would be personal data in a public package. A rule (adblock list) or host (host lists, polkadot list) that contains
// one anywhere in it (case-insensitive, ASCII) is dropped.
// The identifiers are NOT in this file or anywhere else in the project. They are read at build time from a PRIVATE file
// outside the repository (plain words, one per line, "#" comments allowed), by default
//   ~/.config/clearpath-release/private-identifiers.txt   (mode 600; env CLEARPATH_PRIVATE_IDENTIFIERS names another file)
// `rules.mjs build --release` refuses to run without it. Library callers (tests, fixtures) get no filtering until
// they call setOwnerIdentifiers([...]) with their own list; the tests use a fake word list.
let OWNER_WORDS = [];
export function parseOwnerIdentifiers(text) {
  return [...new Set(String(text).split(/\r?\n/).map((l) => l.replace(/#.*$/, "").trim().toLowerCase()).filter(Boolean))];
}
export const privateIdentifiersPath = () => process.env.CLEARPATH_PRIVATE_IDENTIFIERS || path.join(os.homedir(), ".config", "clearpath-release", "private-identifiers.txt");
export function setOwnerIdentifiers(words) {
  for (const w of words) if (typeof w !== "string" || !/^[\x21-\x7e]{3,}$/.test(w)) throw new Error("owner identifier must be 3 or more printable ASCII characters, no spaces");
  OWNER_WORDS = words.map((w) => w.toLowerCase());
  return OWNER_WORDS.length;
}
export function loadOwnerIdentifiers(file = privateIdentifiersPath()) {
  let text;
  try { text = fs.readFileSync(file, "utf8"); } catch (e) { return { ok: false, file, why: "cannot read: " + (e.code || e.message) }; }
  const words = parseOwnerIdentifiers(text);
  if (words.length === 0) return { ok: false, file, why: "no identifiers in it" };
  return { ok: true, file, count: setOwnerIdentifiers(words) };
}
export function namesOwnerIdentifier(line) {
  if (OWNER_WORDS.length === 0) return false;
  const lower = line.replace(/[A-Z]/g, (c) => String.fromCharCode(c.charCodeAt(0) + 32));
  return OWNER_WORDS.some((w) => lower.includes(w));
}

const HOST = /^(?=.{4,253}$)([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]([a-z0-9-]{0,61}[a-z0-9])?$/;
export function normalizePolkadotPhishing(text) {
  const data = JSON.parse(text);
  const allow = new Set((data.allow || []).map((h) => String(h).toLowerCase()));
  const dropped = { not_a_host: 0, allowed_upstream: 0, duplicate: 0, owner_identifier: 0 };
  const hosts = new Set();
  for (const raw of data.deny || []) {
    const host = String(raw).toLowerCase().replace(/^(www\.)+/, "");
    if (!HOST.test(host)) { dropped.not_a_host++; continue; }
    if (namesOwnerIdentifier(host)) { dropped.owner_identifier++; continue; }
    if (allow.has(host) || allow.has("www." + host)) { dropped.allowed_upstream++; continue; }
    if (hosts.has(host)) { dropped.duplicate++; continue; }
    hosts.add(host);
  }
  const sorted = [...hosts].sort();
  return { text: sorted.map((h) => `||${h}^`).join("\n") + "\n", rules: sorted.length, dropped };
}

// A list of hosts, one per line ("host") or in hosts-file form
// ("0.0.0.0 host"); "#" and "!" lines are comments. Each host becomes "||host^" (the host and every host below it).
export const neverBlockHosts = () => new Set(fs.readFileSync(path.join(HERE, "never-block-hosts.txt"), "utf8").split("\n").map((l) => l.trim()).filter((l) => l && !l.startsWith("#")));
export function normalizeHostList(text, neverBlock = neverBlockHosts()) {
  if (/^\s*\[/.test(text)) text = JSON.parse(text).map(String).join("\n");
  const dropped = { comment: 0, not_a_host: 0, duplicate: 0, never_block: 0, owner_identifier: 0 };
  const hosts = new Set();
  for (let line of text.split(/\r?\n/)) {
    line = line.trim();
    if (!line || line.startsWith("#") || line.startsWith("!")) { if (line) dropped.comment++; continue; }
    const fields = line.split(/\s+/);
    let host = (fields.length >= 2 && /^(0\.0\.0\.0|127\.0\.0\.1)$/.test(fields[0]) ? fields[1] : fields[0]).toLowerCase().replace(/^(www\.)+/, "");
    if (!HOST.test(host)) { dropped.not_a_host++; continue; }
    if (neverBlock.has(host)) { dropped.never_block++; continue; }
    if (namesOwnerIdentifier(host)) { dropped.owner_identifier++; continue; }
    if (hosts.has(host)) { dropped.duplicate++; continue; }
    hosts.add(host);
  }
  const sorted = [...hosts].sort();
  return { text: sorted.map((h) => `||${h}^`).join("\n") + "\n", rules: sorted.length, dropped };
}

function headerVersion(text) {
  const version = /^! Version: *(\S+)/m.exec(text);
  const modified = /^! Last modified: *(.+)$/m.exec(text);
  return (version ? version[1] : modified ? modified[1].trim() : "unversioned").replace(/[^\x20-\x7e]/g, "").slice(0, 64);
}

const sourcePath = (s) => path.join(HERE, "sources", s.id + (s.format === "polkadot-json" ? ".json" : ".txt"));
const readConfig = () => JSON.parse(fs.readFileSync(path.join(HERE, "sources.json"), "utf8")).sources;

// "fetch" downloads every list; "fetch <id> ..." downloads only the named lists and keeps the others pinned as they are
// (so adding a list does not silently change every other list). Each source records when it was fetched.
async function cmdFetch(only = []) {
  const now = new Date().toISOString().replace(/\.\d+Z$/, "Z");
  const lockPath = path.join(HERE, "sources.lock.json");
  const old = only.length && fs.existsSync(lockPath) ? JSON.parse(fs.readFileSync(lockPath, "utf8")) : { sources: {} };
  const lock = { _about: "What 'fetch' downloaded. 'build' uses exactly these files; the hashes pin them.", fetched: now, sources: {} };
  const config = readConfig();
  for (const id of only) if (!config.some((s) => s.id === id)) throw new Error(`${id}: not in sources.json`);
  for (const s of config) {
    if (s.format === "local") continue;
    if (only.length && !only.includes(s.id)) {
      if (!old.sources[s.id]) throw new Error(`${s.id}: not fetched yet; fetch it too`);
      lock.sources[s.id] = { fetched: old.fetched, ...old.sources[s.id] };
      continue;
    }
    const response = await fetch(s.url, { redirect: "follow", headers: { "user-agent": "clearpath-rules-builder" } });
    if (!response.ok) throw new Error(`${s.id}: HTTP ${response.status} from ${s.url}`);
    const body = Buffer.from(await response.arrayBuffer());
    if (body.length < 1000) throw new Error(`${s.id}: implausibly small download (${body.length} bytes)`);
    fs.writeFileSync(sourcePath(s), body);
    lock.sources[s.id] = { url: s.url, fetched: now, bytes: body.length, sha256: sha256(body) };
    console.log(`fetched ${s.id}: ${body.length} bytes  sha256 ${sha256(body).slice(0, 16)}…`);
  }
  fs.writeFileSync(lockPath, JSON.stringify(lock, null, 1) + "\n");
}

// An unbreak line lifts blocking or hiding ON NAMED SITES ONLY, never everywhere: "@@<pattern>$...,domain=a|b"
// (no "~" exclusions only) or "a,b#@#<selector>" (no generic "#@#").
export function isSiteScopedException(line) {
  const hiding = /^([^#]*)#@#./.exec(line);
  if (hiding) return hiding[1].split(",").some((d) => d && !d.startsWith("~"));
  if (!line.startsWith("@@")) return false;
  const dollar = line.lastIndexOf("$");
  if (dollar < 0) return false;
  const domain = line.slice(dollar + 1).split(",").find((o) => /^domain=/.test(o));
  return !!domain && domain.slice(7).split("|").some((d) => d && !d.startsWith("~"));
}

// The C++ file that builds the stub resources into the browser.
function cmdResourcesCc(args) {
  const out = args[0];
  if (!out) throw new Error("usage: resources-cc <path of components/web3_protection/stub_resources.cc>");
  const json = stubResourcesJson();
  if (json.includes(")json\"")) throw new Error("resource text would end the C++ raw string");
  const cc = `/* Web3 browser. This Source Code Form is subject to the terms of the Mozilla
 * Public License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/. */

// GENERATED by core/rules/rules.mjs resources-cc from core/rules/resources/
// (stub resources, MPL-2.0) and core/rules/scriptlets/
// (uBlock Origin's scriptlets, GPL-3.0-or-later, see the licence and source
// recorded there). Do not edit by hand: edit / import the resources there,
// review them like code, and generate this file again.

#include "brave/components/web3_protection/stub_resources.h"

namespace web3_protection {

std::string_view StubResourcesJson() {
  // sha256 of the JSON: ${sha256(Buffer.from(json))}
  static constexpr char kJson[] = R"json(${json})json";
  return kJson;
}

}  // namespace web3_protection
`;
  fs.writeFileSync(out, cc);
  console.log(`${out}: ${stubResourceManifest().length} stub resources + ${scriptletManifest().length} scriptlet resources, json sha256 ${sha256(Buffer.from(json))}`);
}

// The built-in high-value names (high-value-names.txt) as a C++ initializer list.
export function highValueNames() {
  const names = fs.readFileSync(path.join(HERE, "high-value-names.txt"), "utf8").split("\n").map((l) => l.trim()).filter((l) => l && !l.startsWith("#")).map((l) => l.split(/\s+/)[0]);
  for (const n of names) if (!/^[a-z0-9][a-z0-9-]*(\.[a-z0-9][a-z0-9_-]*)*\.[a-z0-9]+$/.test(n)) throw new Error("not a lower-case ASCII Web3 name: " + n);
  if (new Set(names).size !== names.length) throw new Error("a name is listed twice");
  return names;
}
function cmdHighValueInc(args) {
  const out = args[0];
  if (!out) throw new Error("usage: high-value-inc <path of components/web3_protection/high_value_names.inc>");
  const names = highValueNames();
  fs.writeFileSync(out, `// GENERATED by core/rules/rules.mjs high-value-inc from core/rules/high-value-names.txt
// Do not edit by hand: edit and review the list there, then generate
// this file again.
${names.map((n) => `"${n}",`).join("\n")}
`);
  console.log(`${out}: ${names.length} names`);
}

// Live threat-list updates: the hosts a known-threat list may never block as a whole, as a
// C++ initializer list for the browser's own check of downloaded lists (components/web3_protection/threat_list_text.cc).
// Tracker list updates: the names the browser's own copy of normalizeAdblockList accepts
// (components/web3_protection/threat_list_text.cc), so a downloaded EasyList is cut exactly like the bundled one.
function cmdAdblockNamesInc(args) {
  const out = args[0];
  if (!out) throw new Error("usage: adblock-names-inc <path of components/web3_protection/adblock_names.inc>");
  const q = (set) => [...set].sort().map((n) => { if (!/^[A-Za-z0-9._:/-]+$/.test(n)) throw new Error("bad name: " + n); return `"${n}",`; }).join("\n");
  fs.writeFileSync(out, `// GENERATED by core/rules/rules.mjs adblock-names-inc from core/rules/resources/manifest.json and
// core/rules/scriptlets/manifest.json. Do not edit by hand. Sorted (binary search).
// The stub resources a "redirect=" may name:
#define CLEARPATH_STUB_RESOURCE_NAMES ${q(stubResourceNames()).replaceAll("\n", " ")}
// The scriptlets a "+js(...)" may name:
#define CLEARPATH_SCRIPTLET_NAMES ${q(scriptletNames()).replaceAll("\n", " ")}
`);
  console.log(`${out}: ${stubResourceNames().size} stub names, ${scriptletNames().size} scriptlet names`);
}

function cmdNeverBlockInc(args) {
  const out = args[0];
  if (!out) throw new Error("usage: never-block-inc <path of components/web3_protection/never_block_hosts.inc>");
  const hosts = [...neverBlockHosts()].sort();
  for (const h of hosts) if (!HOST.test(h)) throw new Error("not a host: " + h);
  fs.writeFileSync(out, `// GENERATED by core/rules/rules.mjs never-block-inc from core/rules/never-block-hosts.txt
// Do not edit by hand: edit and review the list there, then generate this file
// again. Sorted (binary search).
${hosts.map((h) => `"${h}",`).join("\n")}
`);
  console.log(`${out}: ${hosts.length} hosts`);
}

function cmdBuild(serial = "01", channel = "development") {
  if (channel !== "development" && channel !== "release") throw new Error("channel must be development or release");
  if (!/^\d\d$/.test(serial)) throw new Error("serial must be two digits");
  // The maintainers' identifiers come from a private file outside the repository (see namesOwnerIdentifier above).
  const own = loadOwnerIdentifiers();
  if (!own.ok && channel === "release") throw new Error("release lists are not built without the private identifier file (" + own.file + ": " + own.why + "); see the comment above namesOwnerIdentifier in rules.mjs");
  console.log(own.ok ? "owner identifiers: " + own.count + " read from the private file (not printed)" : "owner identifiers: private file not available (" + own.why + "): this development list is NOT filtered for them");
  const lock = JSON.parse(fs.readFileSync(path.join(HERE, "sources.lock.json"), "utf8"));
  const report = { created: lock.fetched, sections: [] };
  const sections = [];
  for (const s of readConfig()) {
    let raw, normalized, version;
    if (s.format === "local") {
      const file = s.file || "compat-exceptions.txt";
      raw = fs.readFileSync(path.join(HERE, file));
      normalized = normalizeAdblockList(raw.toString("utf8"));
      version = sha256(raw).slice(0, 12);
      if (normalized.rules === 0) { report.sections.push({ id: s.id, rules: 0, note: "empty: left out of the file" }); continue; }
      const lines = normalized.text.split("\n").filter(Boolean);
      if (s.id === "clearpath-unbreak") {
        const bad = lines.filter((l) => !isSiteScopedException(l));
        if (bad.length) throw new Error(`${file}: every line must be an exception for named sites only ("@@...$...domain=<site>" or "<site>#@#selector"): ${bad.slice(0, 3).join(" | ")}`);
      } else if (lines.some((l) => !l.startsWith("@@"))) throw new Error(`${file} may contain exception (@@) rules only`);
    } else {
      raw = fs.readFileSync(sourcePath(s));
      const pinned = lock.sources[s.id];
      if (!pinned || sha256(raw) !== pinned.sha256) throw new Error(`${s.id}: sources/ does not match sources.lock.json; run fetch again`);
      const text = raw.toString("utf8");
      normalized = s.format === "polkadot-json" ? normalizePolkadotPhishing(text) : s.format === "host-list" ? normalizeHostList(text) : normalizeAdblockList(text);
      version = s.format === "polkadot-json" || s.format === "host-list" ? "fetched " + (pinned.fetched || lock.fetched).slice(0, 10) : headerVersion(text);
    }
    sections.push({ id: s.id, kind: s.kind, title: s.title, source_url: s.url, license: s.license, source_version: version, source_sha256: sha256(raw), text: normalized.text });
    report.sections.push({ id: s.id, kind: s.kind, source_version: version, source_bytes: raw.length, rules: normalized.rules, ...(normalized.element_hiding !== undefined ? { element_hiding: normalized.element_hiding } : {}), ...(normalized.redirects ? { redirects_to_stub_resources: normalized.redirects } : {}), ...(normalized.scriptlets ? { scriptlets: normalized.scriptlets } : {}), ...(normalized.procedural ? { procedural_or_action: normalized.procedural } : {}), bytes: Buffer.byteLength(normalized.text), left_out: normalized.dropped });
  }
  const rulesVersion = Number(lock.fetched.slice(0, 10).replaceAll("-", "") + serial);
  // A list for the production key is built with channel "release" (the browser refuses a head whose channel differs from its key's: ruleset.cc key->channel)
  const { head, payload, metadata } = assemble({ sections, rulesVersion, created: lock.fetched, channel });
  fs.mkdirSync(path.join(HERE, "dist"), { recursive: true });
  fs.writeFileSync(path.join(HERE, "dist", "ruleset.head"), head);
  fs.writeFileSync(path.join(HERE, "dist", "ruleset.payload"), payload);
  report.rules_version = rulesVersion; report.payload_bytes = payload.length; report.payload_sha256 = metadata.payload_sha256;
  report.total_rules = metadata.sections.reduce((n, s) => n + s.rules, 0);
  fs.writeFileSync(path.join(HERE, "dist", "BUILD_REPORT.json"), JSON.stringify(report, null, 1) + "\n");
  console.log(JSON.stringify(report, null, 1));
}

function cmdSign(args) {
  const head = fs.readFileSync(path.join(HERE, "dist", "ruleset.head"));
  const payload = fs.readFileSync(path.join(HERE, "dist", "ruleset.payload"));
  let key, keyId;
  const headChannel = JSON.parse(head.toString("utf8").split("\n").find((l) => l.trim().startsWith("{")) || "{}").channel;
  if (args[0] === "--dev" && headChannel !== "development") throw new Error(`the head says channel "${headChannel}": the development key signs the development channel only (build without --release)`);
  if (args[0] === "--key" && headChannel !== "release") throw new Error(`the head says channel "${headChannel}": a production key signs the release channel only (build with --release)`);
  if (args[0] === "--dev") { key = devKey(); keyId = DEV_KEY_ID; }
  // The production key is kept encrypted: its passphrase comes from
  // CLEARPATH_KEY_PASSPHRASE (set with "read -s", never written to a file).
  else if (args[0] === "--key" && args[1] && args[2]) { key = crypto.createPrivateKey({ key: fs.readFileSync(args[1]), passphrase: process.env.CLEARPATH_KEY_PASSPHRASE }); keyId = args[2]; }
  else throw new Error("usage: sign --dev | sign --key <private key PEM outside the project> <key id>");
  const out = path.join(HERE, "dist", "clearpath-rules.cprs");
  const file = sign(head, payload, key, keyId);
  fs.writeFileSync(out, file);
  console.log(`signed with ${keyId}${keyId === DEV_KEY_ID ? " (PUBLIC development key: proves the file is intact, not who made it)" : ""}`);
  console.log(`${out}  ${file.length} bytes  sha256 ${sha256(file)}`);
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const [command, ...args] = process.argv.slice(2);
  try {
    if (command === "fetch") await cmdFetch(args);
    else if (command === "build") cmdBuild(args.find((x) => /^\d\d$/.test(x)), args.includes("--release") ? "release" : "development");
    else if (command === "sign") cmdSign(args);
    else if (command === "manifest") cmdManifest(args);
    else if (command === "stage") cmdStage(args);
    else if (command === "resources-cc") cmdResourcesCc(args);
    else if (command === "high-value-inc") cmdHighValueInc(args);
    else if (command === "never-block-inc") cmdNeverBlockInc(args);
    else if (command === "adblock-names-inc") cmdAdblockNamesInc(args);
    else if (command === "verify" || command === "inspect") {
      const result = verify(fs.readFileSync(args[0]));
      if (result.error) { console.log("REJECTED: " + result.error); process.exit(1); }
      console.log(command === "inspect" ? JSON.stringify(result.metadata, null, 1) : `OK  key ${result.keyId}  version ${result.metadata.rules_version}  created ${result.metadata.created}  rules ${result.metadata.sections.reduce((n, s) => n + s.rules, 0)}`);
    } else { console.log("usage: rules.mjs fetch | build [serial] [--release] | sign --dev | verify <file> | inspect <file>"); process.exit(2); }
  } catch (e) { console.error("FAILED: " + e.message); process.exit(1); }
}
