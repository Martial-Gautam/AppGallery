"""Conservative discovery for flat GoRoute tables using prefixed screen imports."""
from collections import defaultdict
from pathlib import Path
import re

# Preserve string tokens and discard comments. Complex literals and directives
# which might conceal a dependency disable discovery for this application.
TOKEN = re.compile(r"""//[^\n]*|/\*.*?\*/|'(?:\\.|[^'\\\n])*'|"(?:\\.|[^"\\\n])*"|[\w$]+|\S""", re.S)


def tokens(source):
    if any(s in source for s in ("'''", '"""', '/*', '${', '\\$')):
        raise ValueError('Unsupported Dart syntax')
    return [t for t in TOKEN.findall(source) if not t.startswith('//')]


def imports(words, file, package):
    for i, word in enumerate(words):
        if word == 'part':
            raise ValueError('Part directive')
        if word not in ('import', 'export'):
            continue
        uri, *rest = words[i+1:words.index(';', i)]
        if uri[0] not in "'\"" or 'if' in rest or 'deferred' in rest or '\\' in uri:
            raise ValueError('Unsupported import')
        uri = uri[1:-1]
        if uri.startswith('package:' + package + '/'):
            path = Path('lib') / uri.split('/', 1)[1]
        elif uri.startswith(('package:', 'dart:')):
            continue
        else:
            path = Path(file).parent / uri
        if path.is_absolute() or ':' in str(path) or '%' in uri:
            raise ValueError('Nonlocal path')
        yield path, rest[1] if len(rest) == 2 and rest[0] == 'as' else None


def builders(words):
    """Identify builder token spans. Reject nested, computed or redirected routes."""
    spans = {}
    for i, word in enumerate(words):
        if word in ('ShellRoute', 'StatefulShellRoute', 'redirect', 'initialLocation'):
            raise ValueError('Dynamic routing')
        if word != 'GoRoute' or words[i+1] != '(':
            continue
        depth, route, start = 0, None, None
        for j in range(i+1, len(words)):
            token = words[j]
            if depth == 1 and words[j+1:j+2] == [':']:
                if token == 'path':
                    value = words[j+2]
                    if not re.fullmatch(r"""['"]/[-\w/]*['"]""", value) or words[j+3] not in (',', ')'):
                        raise ValueError('Computed route')
                    route = value[1:-1]
                elif token == 'builder':
                    start = j+2
                else:
                    raise ValueError('Unsupported route argument')
            if token in ('(', '[', '{'):
                depth += 1
            elif token in (')', ']', '}'):
                depth -= 1
            if depth == 0:
                break
        if depth or not route or start is None or route in spans:
            raise ValueError('Ambiguous route')
        spans[route] = range(start, j)
    return spans


def discover(app, entry):
    package = re.search(r'^name:\s*([\w]+)\s*$', (app/'pubspec.yaml').read_text(), re.M)
    if not package:
        return {}
    files = {str(f.relative_to(app)): tokens(f.read_text()) for f in (app/'lib').rglob('*.dart')}
    if entry not in files:
        return {}
    words = files[entry]
    spans = builders(words)
    if '/' not in spans:
        return {}
    edges = defaultdict(set)
    seeds = defaultdict(set)
    for file, source in files.items():
        for path, prefix in imports(source, file, package[1]):
            dest = str((app/path).resolve().relative_to(app.resolve()))
            if dest not in files:
                raise ValueError('Unresolved import')
            if file == entry and prefix:
                uses = [i for i, t in enumerate(words) if t == prefix and words[i-1] != 'as']
                routes = {route for route, span in spans.items() for i in uses if i in span}
                if (len(routes) == 1 and '/' not in routes and
                        all(i in spans[next(iter(routes))] for i in uses)):
                    seeds[dest].update(routes)
                    continue
            edges[file].add(dest)

    return exclusive(edges, seeds, files, entry)


def exclusive(edges, seeds, files, entry):
    def reachable(roots):
        seen, pending = set(), list(roots)
        while pending:
            node = pending.pop()
            if node not in seen:
                seen.add(node)
                pending.extend(edges[node])
        return seen

    owners = defaultdict(set)
    for root, routes in seeds.items():
        for node in reachable([root]):
            owners[node].update(routes)
    shared = reachable((set(files) - owners.keys()) | {entry})
    return {file: sorted(routes) for file, routes in owners.items()
            if file not in shared and len(routes) == 1}


def discover_ast(app, entry):
    from dart_scan import scan
    package = re.search(r'^name:\s*([\w]+)\s*$', (app/'pubspec.yaml').read_text(), re.M)
    if not package:
        return {}
    files = scan(app)
    routes = files.get(entry, {}).get('routes', [])
    if '/' not in routes:
        return {}
    edges, seeds = defaultdict(set), defaultdict(set)
    for file, unit in files.items():
        if unit['unsafe'] or file != entry and unit['routes']:
            return {}
        for directive in unit['imports']:
            uri = directive['uri']
            if uri.startswith('package:' + package[1] + '/'):
                path = Path('lib') / uri.split('/', 1)[1]
            elif uri.startswith(('dart:', 'package:')):
                continue
            else:
                path = Path(file).parent / uri
            if path.is_absolute() or ':' in str(path) or '%' in uri:
                return {}
            dest = str((app/path).resolve().relative_to(app.resolve()))
            if dest not in files:
                return {}
            owners = directive['owners']
            if file == entry and len(owners) == 1 and owners[0] != '/':
                seeds[dest].add(owners[0])
            else:
                edges[file].add(dest)
    # A parent is built underneath all of its children.
    return {file: sorted(r for r in routes if r == owner or r.startswith(owner + '/'))
            for file, (owner,) in exclusive(edges, seeds, files, entry).items()}
