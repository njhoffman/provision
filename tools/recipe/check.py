#!/usr/bin/env python3
"""recipe check [NAME...] [--json] [--plain] [--jobs N]: does each catalog row's
source still exist? Read-only: asks the package index of each method (apt
cache, PyPI, npm, crates.io, the Go proxy, RubyGems, Snap Store, Flathub,
Launchpad), follows links, and for recipe files checks their URLs and
`src OWNER/REPO` repositories, and that the GitHub release assets they download
still exist: a `releases/download/$TAG/NAME` URL built at run time, or a jq
`.assets[] | select(.name | endswith("X"))` filter, must match an asset of the
newest release (the latest one when the recipe asks `/releases/latest`).
Nothing is installed.

Status per row: ok, moved (a URL or repository redirects elsewhere: update
it), missing (gone from its index, or the URL fails), skip (nothing to check
without installing). Exit 1 when a row is moved or missing.
"""
import argparse
import concurrent.futures as cf
import json
import os
import re
import shlex
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
RECIPES = ROOT / 'deploy' / 'recipes'
UA = 'shell-recipe-check/1 (+https://github.com/njhoffman/shell)'
URL_RE = re.compile(r'https?://[^\s"\'`<>)\]},;|]+')
TIMEOUT = 20


def rows(catalog=RECIPES / 'catalog.tsv'):
    out = []
    for line in catalog.read_text().splitlines():
        if not line.strip() or line.startswith('#'):
            continue
        f = line.split('\t')
        f += ['-'] * (5 - len(f))
        out.append({'name': f[0], 'method': f[1], 'source': f[2], 'tags': f[3], 'desc': f[4]})
    return out


def http(url, method='HEAD', headers=None):
    """(status, final_url) following redirects; GET when HEAD is refused."""
    h = {'User-Agent': UA, **(headers or {})}
    for m in ((method, 'GET') if method == 'HEAD' else (method,)):
        req = urllib.request.Request(url, method=m, headers=h)
        try:
            with urllib.request.urlopen(req, timeout=TIMEOUT) as r:
                return r.status, r.geturl()
        except urllib.error.HTTPError as e:
            if m == 'HEAD' and e.code in (403, 405, 404, 400, 501):
                continue
            return e.code, url
        except (urllib.error.URLError, TimeoutError, OSError) as e:
            return 0, str(getattr(e, 'reason', e))
    return 0, url


def fetch_json(url):
    """(json, error) of a GET; GITHUB_TOKEN, when set, lifts the API's 60 requests/hour."""
    h = {'User-Agent': UA, 'Accept': 'application/vnd.github+json'}
    if os.environ.get('GITHUB_TOKEN') and url.startswith('https://api.github.com/'):
        h['Authorization'] = f"Bearer {os.environ['GITHUB_TOKEN']}"
    try:
        with urllib.request.urlopen(urllib.request.Request(url, headers=h), timeout=TIMEOUT) as r:
            return json.load(r), ''
    except urllib.error.HTTPError as e:
        return None, f'HTTP {e.code}'
    except (urllib.error.URLError, TimeoutError, OSError, ValueError) as e:
        return None, str(getattr(e, 'reason', e))


def same_place(a, b):
    """Ignore trailing slashes, http->https and www; anything else is a move."""
    def norm(u):
        p = urllib.parse.urlsplit(u)
        host = p.netloc.lower().removeprefix('www.')
        return host, p.path.rstrip('/').lower()
    return norm(a) == norm(b)


def check_url(url):
    if '$' in url or '{' in url:
        return 'skip', f'{url} (built at run time)'
    code, final = http(url)
    if code == 0:
        return 'missing', f'{url}: {final}'
    if code >= 400:
        return 'missing', f'{url}: HTTP {code}'
    if url.startswith('https://api.github.com/') and final.startswith('https://api.github.com/repositories/'):
        return 'ok', url  # the API answers renamed repos by id; github.com URLs show the rename
    gh_old = re.match(r'https://github\.com/([^/]+/[^/#?]+)', url)
    gh_new = re.match(r'https://github\.com/([^/]+/[^/#?]+)', final)
    if gh_old and gh_new and gh_old.group(1).lower() != gh_new.group(1).lower():
        return 'moved', f'{url} -> {final}'
    if not gh_old and not same_place(url, final):
        # Download and docs sites redirect to mirrors, logins and versioned
        # pages all the time; report the hop but only GitHub renames count.
        return 'ok', f'{url} (redirects to {final})'
    return 'ok', url


def check_repo(repo):
    return check_url(f'https://github.com/{repo}')


def check_apt(pkgs):
    bad = []
    for p in pkgs:
        r = subprocess.run(['apt-cache', 'policy', p], capture_output=True, text=True)
        if 'Candidate: (none)' in r.stdout or not r.stdout.strip():
            bad.append(p)
    return ('missing', 'no apt candidate: ' + ' '.join(bad)) if bad else ('ok', ' '.join(pkgs))


def check_index(url, label, headers=None):
    code, final = http(url, 'GET', headers)
    if code == 200:
        return 'ok', label
    return 'missing', f'{label}: HTTP {code or final}'


def go_module(path):
    """The module the proxy knows: trim /cmd/x and other package paths."""
    path = path.split('@', 1)[0]
    parts = path.split('/')
    for n in range(len(parts), 1, -1):
        mod = '/'.join(parts[:n])
        esc = re.sub(r'[A-Z]', lambda m: '!' + m.group().lower(), mod)
        code, _ = http(f'https://proxy.golang.org/{esc}/@latest', 'GET')
        if code == 200:
            return 'ok', mod
    return 'missing', f'{path}: not on proxy.golang.org'


# Flags whose next word is their value, not the package.
VALUE_FLAGS = {'-tags', '--tags', '--git', '--branch', '--tag', '--rev', '--features', '--suffix', '--python', '--with', '--with-executables-from'}


def positional(words):
    out, skip = [], False
    for w in words:
        if skip:
            skip = False
            continue
        if w in VALUE_FLAGS:
            skip = True
            continue
        if not w.startswith('-'):
            out.append(w)
    return out


def check_row(r):
    m, src, name = r['method'], r['source'], r['name']
    try:
        words = shlex.split(src) if src != '-' else []
    except ValueError:
        words = src.split()
    args = positional(words)
    try:
        if m == 'apt':
            return check_apt([w for w in words if not w.startswith('-')])
        if m == 'ppa':
            ppa = next((w for w in words if w.startswith('ppa:')), '')
            owner, _, archive = ppa[4:].partition('/')
            st, d = check_index(f'https://launchpad.net/~{owner}/+archive/ubuntu/{archive}', ppa)
            return st, d
        if m == 'go':
            return go_module(args[0])
        if m == 'cargo':
            if '--git' in words:
                return check_url(words[words.index('--git') + 1])
            crate = args[0]
            return check_index(f'https://crates.io/api/v1/crates/{crate}', crate)
        if m == 'uv':
            pkg = args[0]
            if pkg.startswith(('git+', 'http://', 'https://')):
                return check_url(re.sub(r'^git\+', '', pkg).split('@')[0].removesuffix('.git'))
            pkg = re.split(r'[\[=<>]', pkg)[0]
            return check_index(f'https://pypi.org/pypi/{pkg}/json', pkg)
        if m == 'npm':
            pkg = args[0]
            base = pkg.rsplit('@', 1)[0] if pkg.count('@') > (1 if pkg.startswith('@') else 0) else pkg
            return check_index('https://registry.npmjs.org/' + urllib.parse.quote(base, safe='@'), base)
        if m == 'gem':
            return check_index(f'https://rubygems.org/api/v1/gems/{args[0]}.json', args[0])
        if m == 'snap':
            return check_index(f'https://api.snapcraft.io/v2/snaps/info/{args[0]}', args[0],
                               {'Snap-Device-Series': '16'})
        if m == 'flatpak':
            return check_index(f'https://flathub.org/api/v2/appstream/{args[0]}', args[0])
        if m in ('cmd', 'link'):
            urls = URL_RE.findall(src)
            return combine([check_url(u) for u in urls]) if urls else ('skip', 'no URL')
        if m == 'recipe':
            return check_recipe(name)
        return 'skip', f'unknown method {m}'
    except Exception as e:  # one bad row must not stop the run
        return 'missing', f'check failed: {e}'


ASSIGN_RE = re.compile(r'^\s*(?:local\s+|readonly\s+|export\s+)?([A-Za-z_][A-Za-z0-9_]*)=(\S+)', re.M)
VAR_RE = re.compile(r'\$\{([A-Za-z_][A-Za-z0-9_]*)(?::?-([^}]*))?\}|\$([A-Za-z_][A-Za-z0-9_]*)')
API_RE = re.compile(r'https://api\.github\.com/repos/([\w.-]+/[\w.-]+)/releases(/latest)?\b')
DOWNLOAD_RE = re.compile(r'https://github\.com/([\w.-]+/[\w.-]+)/releases/download/([^/\s"\']+)/([^\s"\'<>)|;]+)')
SELECT_RE = re.compile(r'\.name\s*\|\s*(endswith|startswith|contains|test)\(\s*"([^"]+)"\s*\)')


def expand(text):
    """TEXT with $VAR / ${VAR:-default} replaced by the recipe's own constant assignments
    (VAR=value with no expansion in it, or ${OVERRIDE:-value}); other variables stay."""
    consts = {}
    for name, value in ASSIGN_RE.findall(text):
        value = value.strip('"\'')
        m = re.fullmatch(r'\$\{[A-Za-z_][A-Za-z0-9_]*:-([^}$]*)\}', value)
        if m:
            value = m.group(1)
        if '$' not in value and '`' not in value and '(' not in value:
            consts.setdefault(name, value)
    def repl(m):
        name = m.group(1) or m.group(3)
        if name in consts:
            return consts[name]
        if m.group(2) is not None and '$' not in m.group(2):
            return m.group(2)
        return m.group(0)
    return VAR_RE.sub(repl, text)


def asset_rules(text):
    """(repo, latest, kind, pattern) for each asset a recipe picks from a GitHub release."""
    rules = []
    for m in DOWNLOAD_RE.finditer(text):
        repo, tag, name = m.groups()
        if '$' not in tag + name:
            continue  # a fixed URL: check_url fetches it
        latest = bool(re.search(rf'api\.github\.com/repos/{re.escape(repo)}/releases/latest', text)) or tag == 'latest'
        # Shell variables in the name stand for anything (a version, an architecture).
        regex = ''.join('.+' if part.startswith('$') else re.escape(part)
                        for part in re.split(r'(\$\{[^}]*\}|\$[A-Za-z_][A-Za-z0-9_]*)', name) if part)
        rules.append((repo, latest, 'name', regex))
    apis = [(m.start(), m.group(1), bool(m.group(2))) for m in API_RE.finditer(text)]
    for m in SELECT_RE.finditer(text):
        before = [a for a in apis if a[0] < m.start()]
        if not before:
            continue
        _, repo, latest = before[-1]  # the release this filter reads: the nearest API call above it
        rules.append((repo, latest, m.group(1), m.group(2)))
    return list(dict.fromkeys(rules))


def asset_matches(kind, pattern, name):
    if kind == 'name':
        return re.fullmatch(pattern, name) is not None
    if kind == 'test':
        return re.search(pattern, name) is not None
    return {'endswith': name.endswith, 'startswith': name.startswith, 'contains': lambda p: p in name}[kind](pattern)


def check_assets(rules):
    """One result per rule: does the newest (or latest) release have a matching asset?"""
    releases, results = {}, []
    for repo, latest, kind, pattern in rules:
        key = (repo, latest)
        if key not in releases:
            url = f'https://api.github.com/repos/{repo}/releases' + ('/latest' if latest else '?per_page=10')
            data, err = fetch_json(url)
            if isinstance(data, list):
                data = next((r for r in data if not r.get('draft')), None)
            releases[key] = (data, err or ('no release' if data is None else ''))
        release, err = releases[key]
        label = f'{repo} asset {kind}({pattern})'
        if release is None:
            # A rate limit or a network error says nothing about the recipe.
            results.append(('missing' if err == 'no release' or err == 'HTTP 404' else 'skip', f'{label}: {err}'))
            continue
        names = [a.get('name', '') for a in release.get('assets', [])]
        tag = release.get('tag_name', '?')
        if any(asset_matches(kind, pattern, n) for n in names):
            results.append(('ok', f'{label} in {tag}'))
        else:
            results.append(('missing', f'{label}: none of the {len(names)} assets of {tag} match'))
    return results


def check_recipe(name):
    f = RECIPES / f'{name}.sh'
    if not f.is_file():
        return 'missing', f'recipes/{name}.sh not found'
    text = expand(f.read_text())
    targets = set()
    # An apt repository's base URL has no index page (404 by design): check
    # the suite's Release file instead, from `deb [opts] URL SUITE ...` lines.
    repos = {}
    for m in re.finditer(r'(?<![.\w-])deb\s+(?:\[[^\]]*\]\s+)?(https?://\S+?)/?\s+(\S+)', text):
        base, suite = m.group(1).rstrip('/'), m.group(2).strip('"\'')
        if '$' in suite or '{' in suite:
            continue
        repos[base] = f'{base}/{suite.rstrip("/")}/Release' if suite.endswith('/') else f'{base}/dists/{suite}/Release'
    for release in repos.values():
        targets.add(('url', release))
    for m in re.finditer(r'^\s*(?:[^#\n]*?\s)?src\s+([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)', text, re.M):
        targets.add(('repo', m.group(1)))
    urls = {u.rstrip('.') for u in URL_RE.findall(text)}
    for u in urls:
        if u.rstrip('/') in repos:
            continue
        # A base the recipe builds other URLs from (PM_API=https://api.github.com/repos/OWNER)
        # need not answer itself: the full URLs, when fixed, are checked instead.
        if any(o.startswith(u.rstrip('/') + '/') and '$' not in o and '{' not in o for o in urls):
            continue
        targets.add(('url', u))
    assets = asset_rules(text)
    if not targets and not assets:
        return 'skip', 'no URL or src'
    return combine([check_repo(v) if k == 'repo' else check_url(v) for k, v in sorted(targets)]
                   + check_assets(assets))


def combine(results):
    """Worst status wins; details of everything not plainly ok."""
    rank = {'missing': 3, 'moved': 2, 'ok': 1, 'skip': 0}
    worst = max((s for s, _ in results), key=rank.get, default='skip')
    notes = [d for s, d in results if s != 'ok' or 'redirects' in d]
    return worst, '; '.join(notes) if notes else f'{len(results)} checked'


COLOR = {'ok': '32', 'moved': '33', 'missing': '31', 'skip': '2'}


def main(argv=None):
    ap = argparse.ArgumentParser(prog='recipe check', description=__doc__.split('\n')[0])
    ap.add_argument('names', nargs='*')
    ap.add_argument('--json', action='store_true')
    ap.add_argument('--plain', action='store_true')
    ap.add_argument('--jobs', type=int, default=16)
    ap.add_argument('--all', action='store_true', help='list ok rows too (default: only problems and a count)')
    a = ap.parse_args(argv)
    rs = rows()
    if a.names:
        known = {r['name'] for r in rs}
        for n in a.names:
            if n not in known:
                print(f'recipe check: no catalog row {n}', file=sys.stderr)
                return 2
        rs = [r for r in rs if r['name'] in a.names]
    with cf.ThreadPoolExecutor(a.jobs) as ex:
        results = list(ex.map(check_row, rs))
    out = [dict(r, status=s, detail=d) for r, (s, d) in zip(rs, results)]
    if a.json:
        print(json.dumps(out, indent=2))
    else:
        color = sys.stdout.isatty() and not a.plain and not os.environ.get('NO_COLOR')
        show = out if (a.all or a.names) else [o for o in out if o['status'] in ('moved', 'missing')]
        w = max((len(o['name']) for o in show), default=4)
        for o in show:
            st = o['status']
            st_s = f"\x1b[{COLOR[st]}m{st:<7}\x1b[m" if color else f'{st:<7}'
            print(f"{o['name']:<{w}}  {o['method']:<7} {st_s} {o['detail']}")
        counts = {k: sum(1 for o in out if o['status'] == k) for k in ('ok', 'moved', 'missing', 'skip')}
        print(f"{len(out)} rows: " + ', '.join(f'{v} {k}' for k, v in counts.items()))
    return 1 if any(o['status'] in ('moved', 'missing') for o in out) else 0


if __name__ == '__main__':
    sys.exit(main())
