"""Opt-in route-local Flutter capture reuse. No cached scripts or build outputs."""
import json
from pathlib import Path
import re
import sys
import tempfile
import zipfile

from capture import read, slug
from scenarios import unique

STATES = ('full', 'signedOut', 'empty', 'error', 'offline', 'loading', 'full_light')
LIMIT = 256 * 1024 * 1024


def dependencies(app):
    path = app / '.screenwalk/routes.json'
    if not path.is_file() or not (app / 'pubspec.lock').is_file():
        return {}
    config = json.loads(path.read_text(), object_pairs_hook=unique)
    if not isinstance(config, dict) or not config:
        raise ValueError('Expected a file to routes map')
    for name, routes in config.items():
        if (not re.fullmatch(r'lib/(?:[\w-]+/)*[\w-]+\.dart', name)
                or not (app / name).is_file() or not isinstance(routes, list)
                or not routes or any(not isinstance(r, str) or not r.startswith('/') for r in routes)):
            raise ValueError('Invalid route mapping')
    return config


def plan(out):
    info = json.loads((out / 'route-inputs.json').read_text())
    paths = (out / 'paths.txt').read_text().splitlines()
    names = {slug(p) for p in paths}
    if (not paths or len(names) != len(paths) or any(not p.startswith('/') for p in paths)
            or info['mapping'].keys() != info['files'].keys()
            or any(not n or n.startswith('_') for n in names)
            or not all(set(routes) <= set(paths) for routes in info['mapping'].values())):
        raise ValueError('Ambiguous or missing route')
    return dict(info, paths=paths)


def members(folder, route):
    name = slug(route)
    file = folder / (name + '.json')
    record = read(file, expected=route)
    if 'failed' in record or record.get('done') is False:
        raise ValueError('Incomplete capture')
    yield file
    for row in [record, *record['popups']]:
        for shot in row['shots']:
            image = shot['file']
            if not image.startswith((name + '@', name + '__')):
                raise ValueError('Unexpected shot name')
            yield folder / image


def save(out, cache):
    info = plan(out)
    cache.parent.mkdir(parents=True, exist_ok=True)
    size = 0
    with tempfile.TemporaryDirectory(dir=cache.parent) as temp:
        pending = Path(temp) / 'new.zip'
        with zipfile.ZipFile(pending, 'w') as z:
            z.writestr('inputs.json', json.dumps(info))
            for state in STATES:
                for route in info['paths']:
                    for file in members(out / state, route):
                        if file.is_symlink() or file.parent.is_symlink():
                            raise ValueError('Linked capture')
                        size += file.stat().st_size
                        if size > LIMIT:
                            raise ValueError('Route cache too large')
                        z.write(file, state + '/' + file.name)
        pending.replace(cache)


def restore(out, cache):
    now = plan(out)
    with zipfile.ZipFile(cache) as z, tempfile.TemporaryDirectory(dir=out) as temp:
        items = z.infolist()
        if (sum(i.file_size for i in items) > LIMIT or len(set(z.namelist())) != len(items)
                or any(i.compress_type != zipfile.ZIP_STORED for i in items)):
            raise ValueError('Invalid route archive')
        old = json.loads(z.read('inputs.json'))
        if (not isinstance(old, dict) or not isinstance(old.get('files'), dict)
                or any(old[k] != now[k] for k in ('family', 'paths', 'mapping'))
                or old['files'].keys() != now['files'].keys()):
            return
        changed = {r for f, routes in now['mapping'].items()
                   if now['files'][f] != old['files'][f] for r in routes}
        keep = [p for p in now['paths'] if p not in changed]
        if not changed or not keep:
            return
        # Validate everything in staging before exposing any skip markers to visit().
        stage = Path(temp)
        for state in STATES:
            folder = stage / state
            folder.mkdir()
            # Route discovery creates an empty full/ directory.
            if (out / state).exists() and any((out / state).iterdir()):
                raise ValueError('Output already populated')
            for route in keep:
                record = folder / (slug(route) + '.json')
                record.write_bytes(z.read(state + '/' + record.name))
                for file in members(folder, route):
                    if file != record:
                        data = z.read(state + '/' + file.name)
                        if not data.startswith(b'\x89PNG\r\n\x1a\n'):
                            raise ValueError('Invalid cached PNG')
                        file.write_bytes(data)
        moved = []
        try:
            for state in STATES:
                (stage / state).rename(out / state)
                moved.append(state)
            (out / 'selective.json').write_text(json.dumps(dict(reusedRoutes=len(keep), refreshedRoutes=len(changed))))
        except OSError:
            for state in moved:
                (out / state).rename(stage / state)
            raise
        print(f'Reused {len(keep)} route(s), refreshing {len(changed)}')


def publish(out, cache):
    from reuse import complete
    pending = out / 'pending-routes.zip'
    if pending.is_file() and complete(json.loads((out / 'report.json').read_text())):
        cache.parent.mkdir(parents=True, exist_ok=True)
        pending.replace(cache)
    else:
        cache.unlink(missing_ok=True)
        pending.unlink(missing_ok=True)


if __name__ == '__main__':
    op, directory, archive = sys.argv[1:]
    try:
        {'restore': restore, 'save': save, 'publish': publish}[op](Path(directory), Path(archive))
    except (OSError, ValueError, KeyError, TypeError, AttributeError, RuntimeError, zipfile.BadZipFile) as exc:
        print(f'Skipping route cache {op} ({type(exc).__name__})')
