import os
from pathlib import Path
import subprocess
import tempfile
import unittest

from compare_gallery import compare
from reuse import pub_key

SETUP = Path(__file__).with_name('setup.sh').resolve()


class CI(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.env = dict(os.environ, PATH=f"{self.root}:{os.environ['PATH']}")

    def fake(self, name, script):
        path = self.root / name
        path.write_text('#!/bin/bash\nset -eu\n' + script)
        path.chmod(0o755)

    def setup_command(self, *args):
        return subprocess.run(['bash', SETUP, *args], env=self.env, cwd=self.root,
                              capture_output=True, text=True).returncode

    def test_sdk_retries_in_clean_directory(self):
        self.fake('git', 'mkdir "${!#}"\nif ! test -f tries; then touch tries; exit 1; fi\ntouch "${!#}/ok"')
        self.assertEqual(self.setup_command('flutter', 'stable', 'sdk'), 0)
        self.assertTrue((self.root / 'sdk/ok').exists())
        self.assertFalse(list(self.root.glob('sdk.tmp.*')))
        self.assertNotEqual(self.setup_command('flutter', 'stable', 'sdk'), 0)

    def test_bounded_downloads(self):
        for status, attempts in [(1, 1), (69, 2), (124, 2), (0, 1)]:
            self.fake('flutter', f'echo "$*" >>calls\nexit {status}')
            calls = self.root / 'calls'
            calls.write_text('')
            self.assertEqual(self.setup_command('pub', '--enforce-lockfile'), status)
            self.assertEqual(calls.read_text().splitlines(), ['pub get --enforce-lockfile'] * attempts)

    def test_pub_key(self):
        key = pub_key(self.root)
        (self.root / 'main.dart').touch()
        self.assertEqual(key, pub_key(self.root))
        for name in ('pubspec.yaml', 'pubspec.lock', 'pubspec_overrides.yaml'):
            (self.root / name).touch()
            self.assertNotEqual(key, pub_key(self.root))
            key = pub_key(self.root)

    def test_image_policy(self):
        base = {'file': ['layout', 'pixels']}
        changed = {'file': ['layout', 'new']}
        self.assertTrue(compare(base, base)['passed'])
        self.assertFalse(compare(base, changed)['passed'])
        self.assertTrue(compare(base, changed, dynamic=True)['passed'])
        self.assertFalse(compare(base, {}, dynamic=True)['passed'])
        self.assertFalse(compare(base, {'file': ['wrong', 'pixels']}, dynamic=True)['passed'])
