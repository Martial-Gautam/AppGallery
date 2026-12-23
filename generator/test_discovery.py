import tempfile
import unittest
from pathlib import Path

from discovery import discover
from compose_reuse import dependencies


class Discovery(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.app = Path(tmp.name)
        (self.app/'pubspec.yaml').write_text('name: demo')
        self.lib = self.app/'lib'
        self.lib.mkdir()
        self.main = self.lib/'main.dart'
        self.code = """
import 'package:demo/page.dart' as page;
import 'home.dart';
final routes = [
 GoRoute(path: '/', builder: (c,s) => Home()),
 GoRoute(path: '/a', builder: (c,s) => const page.Page()),
];
"""
        self.main.write_text(self.code)
        (self.lib/'page.dart').write_text("export 'leaf.dart';")
        (self.lib/'home.dart').touch()
        (self.lib/'leaf.dart').touch()

    def test_transitive_and_shared(self):
        self.assertEqual(discover(self.app, 'lib/main.dart'), {'lib/page.dart':['/a'], 'lib/leaf.dart':['/a']})
        (self.lib/'home.dart').write_text("import 'leaf.dart';")
        self.assertEqual(discover(self.app, 'lib/main.dart'), {'lib/page.dart':['/a']})
        self.main.write_text(self.code + 'final other = page.Page();')
        self.assertEqual(discover(self.app, 'lib/main.dart'), {})

    def test_ambiguous(self):
        for code in [self.code.replace("'/a'", 'pathForA'), self.code + "part 'x.dart';",
                     self.code.replace('builder:', 'redirect:'), self.code.replace('page.dart', 'missing.dart')]:
            self.main.write_text(code)
            with self.assertRaises(ValueError):
                discover(self.app, 'lib/main.dart')

    def test_android_map(self):
        folder = self.app/'.screenwalk'
        folder.mkdir()
        (folder/'scenarios.kt').touch()
        path = folder/'routes.json'
        path.write_text('{".screenwalk/scenarios.kt":["/library"]}')
        self.assertEqual(dependencies(self.app), {'.screenwalk/scenarios.kt':['/library']})
        for bad in ['{"../scenarios.kt":["/x"]}', '{".screenwalk/scenarios.kt":["/"]}']:
            path.write_text(bad)
            with self.assertRaises(ValueError):
                dependencies(self.app)
