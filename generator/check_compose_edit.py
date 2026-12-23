"""Exercise a seeded Notly edit in the pinned workflow's disposable checkout."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import zipfile

from release_gate import require
from reuse import ROOT, route_keys, toolchain


def check(app, out):
    os.chdir(app)
    source = app / '.screenwalk/scenarios.kt'
    config = app / '.screenwalk/routes.json'
    original = source.read_bytes()
    require(not config.exists() and original.count(b'Weekend train guide') == 1, 'Unexpected Notly fixture')
    os.environ.update(CAPTURE_MODE='incremental', SELECTIVE='true', SCREENWALK_SCENARIOS='true',
                      SIZES='412x915x1 360x640x1 800x1280x1 915x412x1 412x915x2')
    tools = toolchain(True)
    with tempfile.TemporaryDirectory() as temp:
        folder = Path(temp)

        def run(name, reuse):
            target = folder / name
            target.mkdir()
            env = os.environ.copy()
            if reuse:
                route_keys(app, app, tools, target, android=True)
                env['ROUTE_ARCHIVE'] = str(folder / 'routes.zip')
            subprocess.run([ROOT / 'android/make.sh', app, target], env=env, check=True)
            return target

        config.write_text(json.dumps({'.screenwalk/scenarios.kt': ['/library', '/detail']}))
        try:
            before = run('before', True)
            require((folder/'routes.zip').is_file(), 'No Compose cache')
            source.write_bytes(original.replace(b'Weekend train guide', b'Sunday train guide'))
            partial = run('partial', True)
            metrics = json.loads((partial/'report.json').read_text())['performance']
            require(metrics.get('selective', {}).get('reusedPictures', 0) > 0, 'Expected Compose reuse')
            clean = run('clean', False)
            with zipfile.ZipFile(before/'gallery.zip') as a, zipfile.ZipFile(partial/'gallery.zip') as b, zipfile.ZipFile(clean/'gallery.zip') as c:
                require(set(b.namelist()) == set(c.namelist()) and all(b.read(f) == c.read(f) for f in c.namelist()),
                        'Partial gallery differs from clean capture')
                edited = {s['route'] for s in json.loads(b.read('gallery.json'))['screens']
                          if any(a.read(k['file']) != b.read(k['file']) for k in s['shots'])}
                require(edited == {'/library', '/detail'}, f'Unexpected changed screens {edited}')
                result = dict(changed=sorted(edited), cleanMatch=True, **metrics['selective'])
                (out/'edit.json').write_text(json.dumps(result))
                print(result)
        finally:
            source.write_bytes(original)
            config.unlink()


if __name__ == '__main__':
    check(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve())
