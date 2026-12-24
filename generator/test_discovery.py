import tempfile
import unittest
from unittest.mock import patch
from pathlib import Path

from discovery import discover, discover_ast
from kotlin_routes import discover as compose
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

    @patch('dart_scan.scan')
    def test_parent_invalidation(self, scan):
        scan.return_value = {
            'lib/main.dart': dict(unsafe=False, routes=['/', '/a', '/a/b', '/aa'],
                                  imports=[dict(uri='page.dart', owners=['/a'])]),
            'lib/page.dart': dict(unsafe=False, routes=[], imports=[]),
        }
        self.assertEqual(discover_ast(self.app, 'lib/main.dart'), {'lib/page.dart': ['/a', '/a/b']})
        scan.return_value['lib/main.dart']['unsafe'] = True
        self.assertEqual(discover_ast(self.app, 'lib/main.dart'), {})

    def test_compose_route(self):
        source = self.app/'app/src/main/java'
        source.mkdir(parents=True)
        file = source/'BookScreen.kt'
        file.write_text('package demo\nimport androidx.compose.runtime.Composable\n'
                        '@Composable fun BookScreen() { Text("Book") }')
        graph = source/'Graph.kt'
        code = 'package demo\ncomposable("book/{id}") { BookScreen() }'
        graph.write_text(code)
        self.assertEqual(compose(self.app), {'app/src/main/java/BookScreen.kt':['/book']})
        for extra in ['\nBookScreen()', '\ncomposable("also") { BookScreen() }']:
            graph.write_text(code + extra)
            self.assertEqual(compose(self.app), {})
