"""Only full-state primary destination pictures are eligible for Compose reuse."""
import json
from pathlib import Path
import re
import sys
import tempfile
import zipfile

from capture import read
from reuse import complete, digest
from scenarios import unique

LIMIT = 128 * 1024 * 1024


def dependencies(app):
    config = json.loads((app / '.screenwalk/routes.json').read_text(), object_pairs_hook=unique)
    if not isinstance(config, dict):
        raise ValueError('Expected Kotlin file to destination mapping')
    for path, routes in config.items():
        if (not re.fullmatch(r'(?:[\w-]+/)*src/main/(?:java|kotlin)/(?:[\w-]+/)*[\w-]+\.kt|\.screenwalk/scenarios\.kt', path)
                or not (app / path).is_file() or not isinstance(routes, list) or not routes
                or any(not isinstance(r, str) or not re.fullmatch('/[A-Za-z0-9_-]+', r) for r in routes)):
            raise ValueError('Invalid Compose dependency')
    return config


def save(work, cache, info):
    if not complete(json.loads((work/'report.json').read_text())):
        return
    paths = (work/'paths.txt').read_text().splitlines()
    if not all(set(routes) <= set(paths) for routes in info['mapping'].values()):
        return
    cache.parent.mkdir(exist_ok=True, parents=True)
    with tempfile.TemporaryDirectory(dir=cache.parent) as temp:
        pending = Path(temp)/'new.zip'
        with zipfile.ZipFile(pending, 'w') as z:
            z.writestr('inputs.json', json.dumps(info))
            for route in paths:
                if not re.fullmatch('/[A-Za-z0-9_-]+', route):
                    continue
                record = read(work/'full'/(route[1:] + '.json'), expected=route, images=True)
                if not record.get('done') or record['popups'] or len(record['shots']) != 1:
                    continue
                shot = record['shots'][0]
                name = shot['file']
                if not re.fullmatch(r'shot-\d+\.png', name):
                    continue
                image = work/'full'/name
                z.write(image, name)
                z.writestr(name + '.json', json.dumps(dict(route=route, texts=record['texts'],
                                                            shot=shot, digest=digest(image))))
        if pending.stat().st_size <= LIMIT:
            pending.replace(cache)


def restore(work, cache, info):
    with zipfile.ZipFile(cache) as z, tempfile.TemporaryDirectory(dir=work) as temp:
        if (sum(i.file_size for i in z.infolist()) > LIMIT or
                any(i.compress_type != zipfile.ZIP_STORED for i in z.infolist())):
            return
        old = json.loads(z.read('inputs.json'))
        if (old['family'] != info['family'] or old['mapping'] != info['mapping']
                or old['files'].keys() != info['files'].keys()):
            return
        changed = {r for f, routes in info['mapping'].items() if old['files'][f] != info['files'][f] for r in routes}
        if not changed:
            return
        stage = Path(temp)/'previous'
        stage.mkdir()
        for name in z.namelist():
            if not re.fullmatch(r'shot-\d+\.png', name):
                continue
            data = json.loads(z.read(name + '.json'))
            if data['route'] in changed:
                continue
            (stage/name).write_bytes(z.read(name))
            if digest(stage/name) != data['digest'] or data['shot']['file'] != name:
                return
            (stage/(name + '.json')).write_text(json.dumps(data))
        stage.rename(work/'previous')


if __name__ == '__main__':
    op, folder, archive, inputs = sys.argv[1:]
    try:
        info = json.loads(Path(inputs).read_text())
        {'restore': restore, 'save': save}[op](Path(folder), Path(archive), info)
    except (OSError, ValueError, TypeError, AttributeError, KeyError, RuntimeError, zipfile.BadZipFile) as exc:
        print(f'Skipping Compose cache {op} ({type(exc).__name__})')
