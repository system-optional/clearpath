#!/usr/bin/env node
// Imports the scriptlet resources ClearPath's lists use from a pinned uBlock Origin source
// tree into core/rules/scriptlets/ (one file per resource + manifest.json + the licence).
//
//   node scriptlets-import.mjs <unpacked uBlock-<tag> dir> <tag> <sha256 of the release tarball>
//
// The uBlock Origin files are PARSED (acorn, from the Chromium checkout), never run: each resource is the exact source
// text of the function (or class) uBlock Origin registers with registerScriptlet() - the same text uBlock Origin itself
// injects (fn.toString()). Only the scriptlets that a "+js(...)" rule of ClearPath's adblock-format lists names are
// taken, plus what they depend on; scriptlets uBlock Origin marks "requiresTrust" are never taken.
// The output is reviewed like code and then built into the browser with `node rules.mjs resources-cc` (code that runs
// in pages ships with the browser, never in a data update).
import fs from "node:fs";
import path from "node:path";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";
import { sha256 } from "./rules.mjs";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const ACORN = path.join(HERE, "../../engine/src/third_party/node/node_modules/acorn");
const acorn = createRequire(import.meta.url)(ACORN);

export function scriptletNamesUsed(texts) {
  const used = new Set();
  for (const text of texts) {
    for (const m of text.matchAll(/#@?#\+js\(\s*([^,)\s]+)/g)) used.add(m[1].endsWith(".js") ? m[1] : m[1] + ".js");
  }
  return used;
}

// Every top-level declaration and every registerScriptlet() call of the uBlock Origin resource modules.
function parseModules(uboDir) {
  const decls = new Map(); // "<file>#<local name>" -> {file, text, kind}
  const imports = new Map(); // "<file>#<local name>" -> "<file>#<exported name>"
  const registrations = [];
  const seen = new Set();
  const visit = (file) => {
    if (seen.has(file)) return;
    seen.add(file);
    const src = fs.readFileSync(file, "utf8");
    const ast = acorn.parse(src, { ecmaVersion: "latest", sourceType: "module" });
    for (let node of ast.body) {
      if (node.type === "ImportDeclaration") {
        const target = path.resolve(path.dirname(file), node.source.value);
        for (const s of node.specifiers) {
          if (s.type === "ImportSpecifier") imports.set(`${file}#${s.local.name}`, `${target}#${s.imported.name}`);
        }
        visit(target);
        continue;
      }
      if (node.type === "ExportNamedDeclaration" && node.declaration) node = node.declaration;
      if (node.type === "FunctionDeclaration" || node.type === "ClassDeclaration") {
        decls.set(`${file}#${node.id.name}`, { file, text: src.slice(node.start, node.end), kind: node.type });
      } else if (node.type === "VariableDeclaration") {
        for (const d of node.declarations) {
          if (d.init && d.init.type === "Identifier") imports.set(`${file}#${d.id.name}`, `${file}#${d.init.name}`);
        }
      } else if (node.type === "ExpressionStatement" && node.expression.type === "CallExpression" &&
                 (node.expression.callee.name === "registerScriptlet" ||
                  (node.expression.callee.type === "MemberExpression" && node.expression.callee.object.name === "builtinScriptlets" &&
                   node.expression.callee.property.name === "push"))) {
        // registerScriptlet(fn, {name, ...}) or builtinScriptlets.push({name, fn, ...})
        const args = node.expression.arguments;
        const details = args.length === 2 ? args[1] : args[0];
        const fn = args.length === 2 ? args[0] : details.properties.find((p) => p.key && p.key.name === "fn").value;
        const prop = (k) => details.properties.find((p) => p.key && (p.key.name === k || p.key.value === k));
        const val = (k) => prop(k) ? prop(k).value : undefined;
        registrations.push({
          file,
          fn: fn.name,
          name: val("name").value,
          aliases: val("aliases") ? val("aliases").elements.map((e) => e.value) : [],
          dependencies: val("dependencies") ? val("dependencies").elements.map((e) => e.type === "Literal" ? { name: e.value } : { ident: e.name }) : [],
          world: val("world") ? val("world").value : "MAIN",
          requiresTrust: val("requiresTrust") ? val("requiresTrust").value === true : false,
        });
      }
    }
  };
  visit(path.join(uboDir, "src/js/resources/scriptlets.js"));
  const resolve = (key) => {
    for (let i = 0; i < 10; i++) {
      if (decls.has(key)) return decls.get(key);
      if (!imports.has(key)) break;
      key = imports.get(key);
    }
    throw new Error("cannot resolve " + key);
  };
  return { registrations, resolve };
}

function main() {
  const [uboDir, tag, tarballSha] = process.argv.slice(2);
  if (!uboDir || !tag || !/^[0-9a-f]{64}$/.test(tarballSha || "")) {
    console.error("usage: scriptlets-import.mjs <unpacked uBlock dir> <tag> <tarball sha256>");
    process.exit(2);
  }
  const sources = JSON.parse(fs.readFileSync(path.join(HERE, "sources.json"), "utf8")).sources;
  const texts = sources.filter((s) => s.format === "adblock").map((s) => fs.readFileSync(path.join(HERE, "sources", `${s.id}.txt`), "utf8"));
  for (const local of ["compat-exceptions.txt", "unbreak.txt"]) texts.push(fs.readFileSync(path.join(HERE, local), "utf8"));
  const used = scriptletNamesUsed(texts);

  const { registrations, resolve } = parseModules(uboDir);
  const byName = new Map();
  for (const r of registrations) for (const n of [r.name, ...r.aliases]) byName.set(n, r);

  const take = new Map();
  const notShipped = [];
  const addWithDeps = (r) => {
    if (take.has(r.name)) return;
    if (r.requiresTrust) throw new Error(`${r.name} requires trust; never shipped`);
    take.set(r.name, r);
    for (const d of r.dependencies) {
      let dep;
      if (d.name) dep = registrations.find((x) => x.name === d.name);
      else {
        const decl = resolve(`${r.file}#${d.ident}`);
        dep = registrations.find((x) => { try { return resolve(`${x.file}#${x.fn}`) === decl; } catch { return false; } });
      }
      if (!dep) throw new Error(`${r.name}: dependency ${JSON.stringify(d)} is not a registered resource`);
      r.depNames = [...(r.depNames || []), dep.name];
      addWithDeps(dep);
    }
  };
  for (const n of [...used].sort()) {
    const r = byName.get(n);
    if (!r) { notShipped.push({ name: n, reason: "not a uBlock Origin scriptlet" }); continue; }
    if (r.requiresTrust) { notShipped.push({ name: n, reason: "requires trust (never shipped)" }); continue; }
    addWithDeps(r);
  }

  const outDir = path.join(HERE, "scriptlets");
  fs.mkdirSync(outDir, { recursive: true });
  const resources = [];
  for (const r of [...take.values()].sort((a, b) => a.name.localeCompare(b.name))) {
    const text = resolve(`${r.file}#${r.fn}`).text + "\n";
    if (!r.name.endsWith(".fn") && !/^function\s/.test(text)) throw new Error(`${r.name}: a scriptlet must be a function`);
    fs.writeFileSync(path.join(outDir, r.name), text);
    resources.push({
      // adblock-rust 0.13 injects only "application/javascript" (or template) resources; the ".fn" helpers they depend on
      // are "fn/javascript" (never usable as a $redirect).
      name: r.name, aliases: r.aliases, mime: r.name.endsWith(".fn") ? "fn/javascript" : "application/javascript", file: r.name,
      dependencies: r.depNames || [], ubo_world: r.world, sha256: sha256(Buffer.from(text)),
      used_by_lists: used.has(r.name) || r.aliases.some((a) => used.has(a)),
    });
  }
  fs.copyFileSync(path.join(uboDir, "LICENSE.txt"), path.join(outDir, "LICENSE-uBlock-Origin.txt"));
  const manifest = {
    _about: "The scriptlet resources (+js(...) rules) ClearPath ships. Verbatim function source from uBlock Origin " +
      "(GPL-3.0-or-later, licence text in LICENSE-uBlock-Origin.txt), limited to the scriptlets that ClearPath's lists " +
      "use and their dependencies, never a scriptlet uBlock Origin marks requiresTrust. Made by scriptlets-import.mjs " +
      "(parses the source, never runs it); reviewed like code; BUILT INTO THE BROWSER by `node rules.mjs resources-cc` " +
      "(code that runs in pages ships with the browser, never in a data update). rules.mjs keeps a +js rule only when " +
      "its scriptlet is listed here. Brave injects every scriptlet into the page's main world (uBlock Origin runs the " +
      "ones marked ubo_world ISOLATED in its content-script world; set-cookie / cookie-remover behave the same there).",
    source: { project: "uBlock Origin", tag, url: `https://github.com/gorhill/uBlock/archive/refs/tags/${tag}.tar.gz`,
              tarball_sha256: tarballSha, files: "src/js/resources/*.js, src/js/arglist-parser.js, src/js/jsonpath.js",
              license: "GPL-3.0-or-later (Raymond Hill and uBlock Origin contributors)" },
    scriptlets_used_by_lists: [...used].sort(),
    not_shipped: notShipped,
    resources,
  };
  fs.writeFileSync(path.join(outDir, "manifest.json"), JSON.stringify(manifest, null, 1) + "\n");
  console.log(`${resources.length} resources (${resources.filter((r) => r.used_by_lists).length} named by rules), not shipped: ${JSON.stringify(notShipped)}`);
}

main();
