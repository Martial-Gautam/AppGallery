import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from capture_queue import compress, ordered


class CaptureQueue(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.full = self.root / 'full'
        self.full.mkdir()

    def test_stable_longest_first(self):
        for name, path, seconds in [('root', '/', 5), ('a.b', '/a/b', 9), ('x', '/x', 5),
                                    ('_12..abc', '+12..abc', 7), ('s', '/other', 50)]:
            (self.full / f'{name}.json').write_text(json.dumps(dict(path=path, seconds=seconds)))
        (self.full / 'bad.json').write_text('{')
        routes = ['/bad', '/x', '/s', '/', '/a/b', '+12..abc', '/missing']
        self.assertEqual(ordered(self.root, routes), ['/a/b', '+12..abc', '/x', '/', '/bad', '/s', '/missing'])

    @patch('capture_queue.subprocess.run')
    def test_identical_inputs_only(self, run):
        other = self.root / 'empty'
        other.mkdir()
        a, b, c = self.full / 'a.png', other / 'b.png', other / 'c.png'
        link = self.full / 'link.png'
        link.symlink_to(a)
        for f in (a, b, c):
            f.write_bytes(b'p' * 30 + (b'c' if f == c else b'a'))

        def fake(command, **kwargs):
            original = command[-1].read_bytes()
            command[command.index('--output') + 1].write_bytes(original[:24] + original[-1:])
            return type('Result', (), {'returncode': 0})

        run.side_effect = fake
        compress(self.root, 2)
        self.assertEqual(run.call_count, 2)
        self.assertEqual(a.read_bytes(), b.read_bytes())
        self.assertNotEqual(a.stat().st_ino, b.stat().st_ino)
        self.assertNotEqual(a.read_bytes(), c.read_bytes())
        self.assertTrue(link.is_symlink())
        self.assertEqual(a.stat().st_size, 25)

    @patch('capture_queue.subprocess.run')
    def test_rejected_quality_keeps_original(self, run):
        path = self.full / 'first.png'
        path.write_bytes(b'original')
        run.return_value.returncode = 99
        compress(self.root, 1)
        self.assertEqual(path.read_bytes(), b'original')
