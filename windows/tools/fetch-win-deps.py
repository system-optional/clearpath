#!/usr/bin/env python3
"""Fetches the Windows-only Chromium/Brave dependencies (DEPS entries with checkout_win) into the Windows engine copy,
at the exact revisions DEPS pins. Skips Google-internal, test-only (updater/enterprise_companion test binaries,
goldctl, apache), Windows-host-only (typescript win), arm64/x86 and optional runtime downloads (screen-ai, soda).
Usage: fetch-win-deps.py <engine dir (contains src/)> [--dry-run]"""
import os, sys, subprocess, json
E = os.path.abspath(sys.argv[1]); DRY = '--dry-run' in sys.argv
SRC = os.path.join(E, 'src'); DT = os.path.join(SRC, 'third_party', 'depot_tools')
SKIP = ('updater/', 'enterprise_companion', 'apache-windows', 'skia_goldctl', 'typescript/windows', 'screen-ai',
        'soda-', 'internal', 'wix', 'widevine', 'chrome/tools/memory')
def parse_deps(text):
    """DEPS as data, without executing it: only `vars = {...}` / `deps = {...}`;
    literals, Var()/Str() and string + string. Anything else raises ValueError."""
    import ast
    def ev(n):
        if isinstance(n, ast.Constant) and isinstance(n.value, (str, int, float, bool, type(None))): return n.value
        if isinstance(n, ast.Dict): return {ev(k): ev(x) for k, x in zip(n.keys, n.values)}
        if isinstance(n, ast.List): return [ev(e) for e in n.elts]
        if isinstance(n, ast.BinOp) and isinstance(n.op, ast.Add):
            a, b = ev(n.left), ev(n.right)
            if isinstance(a, str) and isinstance(b, str): return a + b
        if isinstance(n, ast.Call) and isinstance(n.func, ast.Name) and n.func.id in ('Var', 'Str') and len(n.args) == 1:
            a = ev(n.args[0])
            if isinstance(a, str): return '{%s}' % a if n.func.id == 'Var' else a
        raise ValueError(f'DEPS: unsupported expression at line {getattr(n, "lineno", "?")}')
    out = {}
    for st in ast.parse(text).body:
        if isinstance(st, ast.Assign) and len(st.targets) == 1 and isinstance(st.targets[0], ast.Name) and st.targets[0].id in ('vars', 'deps'):
            out[st.targets[0].id] = ev(st.value)
    return out
def load(path, extra_vars=None):
    g = parse_deps(open(path).read())
    v = dict(g.get('vars', {})); v.update(extra_vars or {})
    return g, v
def fmt(s, v):
    for _ in range(4):
        try: s = s.format(**v)
        except (KeyError, IndexError): break
    return s
def empty(d):
    return not os.path.isdir(d) or len([x for x in os.listdir(d) if x not in ('README.chromium', 'OWNERS', 'DIR_METADATA', 'LICENSE', 'BUILD.gn', 'README.md', '.gitignore')]) == 0
done = []
for sol, deps_path, base in (('chromium', os.path.join(SRC, 'DEPS'), E), ('brave', os.path.join(SRC, 'brave', 'DEPS'), SRC)):
    g, v = load(deps_path)
    v.setdefault('chromium_git', 'https://chromium.googlesource.com')
    for k, d in g.get('deps', {}).items():
        if not isinstance(d, dict): continue
        c = d.get('condition', '')
        if 'checkout_win' not in c or 'checkout_src_internal' in c or any(s in k for s in SKIP): continue
        path = os.path.join(base, k)
        if not empty(path): print('HAVE', k); continue
        if d.get('dep_type') == 'cipd':
            for p in d['packages']:
                pkg = fmt(p['package'], v).replace('${{platform}}', 'linux-amd64').replace('${platform}', 'linux-amd64')
                print('CIPD', k, pkg, p['version'])
                if not DRY:
                    subprocess.run([os.path.join(DT, 'cipd'), 'export', '-root', path, '-ensure-file', '-'],
                                   input=f"{pkg} {p['version']}\n", text=True, check=True)
        elif d.get('dep_type', 'git') == 'git':
            url = fmt(d['url'], v); repo, rev = url.split('@')
            print('GIT ', k, repo, rev)
            if not DRY:
                os.makedirs(path, exist_ok=True)
                for cmd in (['git', 'init', '-q'], ['git', 'fetch', '-q', '--depth', '1', repo, rev], ['git', 'checkout', '-q', 'FETCH_HEAD']):
                    subprocess.run(cmd, cwd=path, check=True)
        done.append(k)
print(json.dumps(done))
