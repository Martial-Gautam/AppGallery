"""Run the pinned syntax parser outside the application's dependency graph."""
from datetime import datetime
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile


def scan(app, *args):
    with tempfile.TemporaryDirectory() as tmp:
        tool = Path(tmp)
        for name in ('pubspec.yaml', 'pubspec.lock', 'scan.dart'):
            shutil.copyfile(Path(__file__).with_name('ast') / name, tool / name)
        for extra in (['--offline'], []):
            result = subprocess.run(['dart', 'pub', 'get', '--enforce-lockfile', *extra],
                                    cwd=tool, capture_output=True, timeout=90)
            if not result.returncode:
                break
        result.check_returncode()
        return json.loads(subprocess.check_output(['dart', tool/'scan.dart', *args],
                                                   cwd=app, timeout=120))


def freeze(app, timestamp, temp):
    if not re.fullmatch(r'\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ', timestamp):
        raise ValueError('Use UTC capture-time YYYY-MM-DDTHH:MM:SSZ')
    datetime.strptime(timestamp, '%Y-%m-%dT%H:%M:%SZ')
    generated = temp/'generated'
    scan(app, timestamp, generated)
    for changed in generated.rglob('*.dart'):
        relative = changed.relative_to(generated)
        original = app/relative
        if original.resolve() != original:
            raise ValueError('Cannot freeze linked sources')
        backup = temp/'original'/relative
        backup.parent.mkdir(parents=True, exist_ok=True)
        original.rename(backup)
        shutil.copyfile(changed, original)


if __name__ == '__main__':
    freeze(Path.cwd(), sys.argv[1], Path(sys.argv[2]))
