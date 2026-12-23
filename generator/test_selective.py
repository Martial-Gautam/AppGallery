import json
from pathlib import Path
import tempfile
import unittest
from zipfile import ZipFile

from reuse import route_keys
from selective import dependencies, restore, save, STATES


class Selective(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.app = self.root / 'app'
        (self.app / 'lib').mkdir(parents=True)
        (self.app / '.screenwalk').mkdir()
        (self.app / 'pubspec.lock').touch()
        self.local = self.app / 'lib/a.dart'
        self.local.write_text('before')
        self.config = self.app / '.screenwalk/routes.json'
        self.config.write_text('{"lib/a.dart":["/a","/b"]}')
        self.cache = self.root / 'routes.zip'
        self.before = self.prepare('before')
        for state in STATES:
            folder = self.before / state
            folder.mkdir()
            for name in ('a','b','root'):
                route = '/' if name == 'root' else '/' + name
                file = name + '@1x1x1.png'
                (folder / file).write_bytes(b'\x89PNG\r\n\x1a\n')
                shot = dict(view='1x1x1', file=file, colors=4, bright=1, errors=[], errorWidgets=0)
                record = dict(path=route, target=route, landed=route, shots=[shot], texts=[], popups=[], done=True)
                (folder / (name + '.json')).write_text(json.dumps(record))
        save(self.before, self.cache)
        self.local.write_text('after')

    def prepare(self, name):
        out = self.root / name
        out.mkdir()
        route_keys(self.app, self.app, ['sdk'], out)
        (out / 'paths.txt').write_text('/\n/a\n/b')
        return out

    def test_changed_routes(self):
        out = self.prepare('after')
        (out / 'full').mkdir()
        restore(out, self.cache)
        for state in STATES:
            self.assertEqual(sorted(p.name for p in (out/state).iterdir()), ['root.json', 'root@1x1x1.png'])

    def test_shared_and_topology_changes(self):
        out = self.prepare('after')
        (out / 'paths.txt').write_text('/\n/a\n/b\n/c')
        restore(out, self.cache)
        self.assertFalse((out / 'full').exists())
        (self.app / 'lib/theme.dart').touch()
        out = self.prepare('shared')
        restore(out, self.cache)
        self.assertFalse((out / 'full').exists())

    def test_broken_late_record_leaves_no_partial_restore(self):
        out = self.prepare('after')
        broken = self.root / 'broken.zip'
        with ZipFile(self.cache) as src, ZipFile(broken, 'w') as dest:
            for key in src.namelist():
                if key != 'full_light/root@1x1x1.png':
                    dest.writestr(key, src.read(key))
        with self.assertRaises(KeyError):
            restore(out, broken)
        self.assertFalse(any((out/s).exists() for s in STATES))

    def test_invalid_mapping(self):
        for text in ['{"../other.dart":["/"]}', '{"lib/a.dart":[]}', '{"lib/a.dart":["/"],"lib/a.dart":["/a"]}']:
            self.config.write_text(text)
            with self.assertRaises(ValueError):
                dependencies(self.app)
