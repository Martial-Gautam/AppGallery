import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

import scenarios


class ScenarioTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.folder = self.root / '.screenwalk'
        self.folder.mkdir()
        (self.root / 'test/_appgallery').mkdir(parents=True)
        (self.root / 'paths.txt').write_text('/login\n/new')
        (self.folder / 'scenarios.dart').write_text('final demo = 1;')

    def prepare(self, **options):
        config = dict(version=1, openers={'90': 'demo'})
        config.update(options)
        (self.folder / 'scenarios.json').write_text(json.dumps(config))
        scenarios.prepare(self.root, self.root, ['staff'])

    def test_capture_required(self):
        self.prepare(roles={'/new': 'staff'}, signedOutOnly=['/login'])
        key = '+90..demo'
        self.assertEqual(scenarios.plans(self.root, []), {key: 'custom.demo'})
        with self.assertRaises(ValueError):
            scenarios.plans(self.root, ['+90..other'])
        with self.assertRaises(ValueError):
            scenarios.verify(self.root)
        (self.root / 'full').mkdir()
        record = dict(path=key, reached=True, done=True, popups=[{'id': 'notice', 'shots': [{}]}])
        (self.root / 'full/_90..demo.json').write_text(json.dumps(record))
        scenarios.verify(self.root)

    def test_invalid(self):
        for options in [dict(version=True), dict(openers={}), dict(unknown=True),
                        dict(openers={'12': 'foo();'}), dict(openers={'../': 'x'}),
                        dict(roles={'/new': 'guest'}), dict(signedOutOnly=['/wrong']),
                        dict(roles={'/new': 'staff'}, signedOutOnly=['/new'])]:
            with self.subTest(options=options), self.assertRaises(ValueError):
                self.prepare(**options)
        with self.assertRaises(ValueError):
            scenarios.unique([('90', 'one'), ('90', 'two')])

    def test_role_hint_keeps_late_start_for_empty(self):
        self.prepare(roles={'/new': 'staff'}, signedOutOnly=['/login'])
        script = Path(scenarios.__file__).with_name('make.sh').read_text()
        visit = script[script.index('visit() {'):script.index('export -f page visit')]
        env = dict(os.environ, POLICY=scenarios.__file__, OUT=str(self.root),
                   END='4102444800', ROLES='staff admin', FAULT_START='after-login')
        trace = subprocess.check_output(['bash', '-c', visit + r'''
page() {
  echo "$2:$1:$ROLE:${LATE:-0}" >>"$OUT/trace"
  echo '{"reached":false}' >"$f.json"
  if [[ $ROLE == staff ]]; then echo '{"reached":true}' >"$f.json"; fi
}
visit empty empty /new
visit signedOut signedOut /new
visit full full /login
cat "$OUT/trace"
'''], env=env, text=True)
        self.assertEqual(trace.splitlines(), ['/new:empty:staff:1', '/new:signedOut::0', '/login:full::0'])

    def test_android_source(self):
        path = self.folder / 'scenarios.kt'
        path.touch()
        with self.assertRaises(ValueError):
            scenarios.source(self.root, path.name)
        path.write_text('package screenwalk')
        self.assertEqual(scenarios.source(self.root, path.name), path)
        path.unlink()
        path.symlink_to(self.root / 'paths.txt')
        with self.assertRaises(ValueError):
            scenarios.source(self.root, path.name)
