"""Internal capture v1. Unversioned Flutter records use the same layout."""
import json
import math
import re


def slug(path):
    return 'root' if path == '/' else re.sub(r'[^A-Za-z0-9_.-]+', '_', path[1:].replace('/', '.'))


def read(file, *, images=False, expected=None):
    def require(ok, field):
        if not ok:
            raise ValueError(f'{file.parent.name}/{file.name}: invalid capture {field}')

    def strings(value):
        return isinstance(value, list) and all(isinstance(s, str) for s in value)

    def shots(record, prefix='', direct=False):
        items = record.get('shots')
        require(isinstance(items, list) and (items or direct), prefix + 'shots (expected v1, regenerate older captures)')
        for i, shot in enumerate(items):
            key = f'{prefix}shots[{i}].'
            require(isinstance(shot, dict), key + 'record')
            name = shot.get('file')
            require(isinstance(name, str) and re.fullmatch(r'[^/\\\x00]+\.png', name), key + 'file')
            if images:
                image = file.parent / name
                require(image.is_file() and not image.is_symlink(), key + 'file (missing or linked image)')
            view = shot.get('view')
            require(isinstance(view, str) and re.fullmatch(r'\d+(?:\.\d+)?(?:x\d+(?:\.\d+)?){2}', view)
                    and all(0 < float(d) < math.inf for d in view.split('x')), key + 'view')
            for field in ('colors', 'errorWidgets'):
                require(type(shot.get(field)) is int and shot[field] >= 0, key + field)
            require(type(shot.get('bright')) in (float, int) and 0 <= shot['bright'] <= 1, key + 'bright')
            require(strings(shot.get('errors')), key + 'errors')

    try:
        row = json.loads(file.read_text())
    except (ValueError, UnicodeError):
        raise ValueError(f'{file.parent.name}/{file.name}: invalid capture JSON') from None
    require(isinstance(row, dict), 'record')
    version = row.get('schemaVersion', 1)
    require(type(version) is int and version == 1, 'schemaVersion (supported version is 1)')
    path = row.get('path')
    require(isinstance(path, str) and path and (expected is None or path == expected), 'path')
    if 'failed' in row:
        require(type(row['failed']) is int and 'shots' not in row, 'failed')
        return row
    require(isinstance(row.get('target'), str), 'target')
    require('landed' in row and isinstance(row['landed'], (str, type(None))), 'landed')
    require(strings(row.get('texts')), 'texts')
    shots(row, direct=path.startswith('+'))
    for field, kind in [('home', str), ('done', bool), ('reached', bool), ('requests', list), ('seconds', int)]:
        require(field not in row or type(row[field]) is kind, field)
    require(strings(row.get('opened', [])), 'opened')
    require(isinstance(row.get('popups'), list), 'popups')
    for i, pop in enumerate(row['popups']):
        key = f'popups[{i}].'
        require(isinstance(pop, dict), key + 'record')
        require(isinstance(pop.get('id'), str) and pop['id'], key + 'id')
        require('name' in pop and isinstance(pop['name'], (str, type(None))), key + 'name')
        require(isinstance(pop.get('page'), bool), key + 'page')
        require(isinstance(pop.get('notice', False), bool), key + 'notice')
        require(isinstance(pop.get('tap', ''), str), key + 'tap')
        require(strings(pop.get('texts')), key + 'texts')
        require(strings(pop.get('places')) and all(re.fullmatch(r'.+:\d+', p) for p in pop['places']), key + 'places')
        require(strings(pop.get('callers', [])) and all(re.fullmatch(r'.+:\d+', p) for p in pop.get('callers', [])), key + 'callers')
        shots(pop, key)
    return row
