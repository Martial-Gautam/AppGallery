"""Validate trusted app scenarios before building and require their output."""
import json
from pathlib import Path
import re
import shutil
import sys


def source(app, name):
    folder = app / '.screenwalk'
    path = folder / name
    if folder.is_symlink() or path.is_symlink() or not path.is_file() or not path.stat().st_size:
        raise ValueError(f'Expected a nonempty regular .screenwalk/{name}')
    return path


def unique(pairs):
    if len(dict(pairs)) != len(pairs):
        raise ValueError('Duplicate scenario key')
    return dict(pairs)


def prepare(app, out, roles):
    config = json.loads(source(app, 'scenarios.json').read_text(), object_pairs_hook=unique)
    if (not isinstance(config, dict) or type(config.get('version')) is not int or
            config['version'] != 1 or config.keys() - {'version', 'openers', 'roles', 'signedOutOnly'}):
        raise ValueError('Expected version 1 scenario configuration')
    openers = config.get('openers')
    if not isinstance(openers, dict) or not 1 <= len(openers) <= 24:
        raise ValueError('Expected 1 to 24 openers')
    for key, symbol in openers.items():
        if (not re.fullmatch('[1-9][0-9]{0,3}', key) or not isinstance(symbol, str)
                or not re.fullmatch('[a-zA-Z][a-zA-Z0-9_]{0,79}', symbol)):
            raise ValueError('Expected numeric opener IDs and public Dart names')
    paths = set((out / 'paths.txt').read_text().splitlines())
    hints = config.get('roles', {})
    public = config.get('signedOutOnly', [])
    if (not isinstance(hints, dict) or not isinstance(public, list)
            or any(path not in paths or role not in roles for path, role in hints.items())
            or any(not isinstance(p, str) or p not in paths or p in hints for p in public)):
        raise ValueError('Check scenario routes and roles against paths.txt and the detected roles')
    shutil.copyfile(source(app, 'scenarios.dart'), app / 'test/_appgallery/scenarios.dart')
    (out / 'scenarios.json').write_text(json.dumps(config))


def plans(out, automatic):
    config = json.loads((out / 'scenarios.json').read_text())
    occupied = {key.split('.')[0] for key in automatic}
    result = {}
    for key, symbol in config['openers'].items():
        if '+' + key in occupied:
            raise ValueError(f'Opener ID {key} already assigned')
        result[f'+{key}..{symbol}'] = f'custom.{symbol}'
    return result


def verify(out):
    for key in plans(out, []):
        path = out / 'full' / ('_' + key[1:] + '.json')
        record = json.loads(path.read_text()) if path.exists() else {}
        if not (record.get('path') == key and record.get('done') and
                record.get('reached') and any(p.get('shots') and p.get('id') in ('notice', 'direct')
                                              for p in record.get('popups', []))):
            raise ValueError(f'Scenario {key} did not capture a popup')


if __name__ == '__main__':
    command, target, *args = sys.argv[1:]
    out = Path(target)
    if command == 'prepare':
        prepare(Path.cwd(), out, args)
    elif command == 'hint':
        config = json.loads((out / 'scenarios.json').read_text())
        route = args[0]
        print('-' if route in config.get('signedOutOnly', []) else config.get('roles', {}).get(route, ''))
    elif command == 'verify':
        verify(out)
    elif command == 'android':
        shutil.copyfile(source(Path.cwd(), 'scenarios.kt'), out)
    else:
        raise SystemExit('Unknown scenario operation')
