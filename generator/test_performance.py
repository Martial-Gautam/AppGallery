import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import zipfile

from check_performance import check_builds, compare_builds
from performance import budget, finish
from reuse import dependency_key, digest, fingerprint, restore, store


class PerformanceTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        self.repo = root / 'repo'
        self.app = self.repo / 'app'
        self.app.mkdir(parents=True)
        self.generator = root / 'generator'
        self.generator.mkdir()
        (root / 'action.yml').write_text('action')
        self.out = root / 'out'
        self.out.mkdir()
        self.cache = root / 'cache'
        self.hit = root / 'hit'

    def key(self, sdk='sdk'):
        return fingerprint(self.app, self.repo, [sdk], self.out / 'fixtures.json', self.generator)

    def test_worker_limits(self):
        self.assertEqual(budget(12, 4, 16 << 20, 0), 4)
        self.assertEqual(budget(8, 8, 4 << 20, 1 << 20), 3)
        self.assertEqual(budget(2, 8, 16 << 20, 512 << 10), 2)
        self.assertEqual(budget(0, 8, 0, 0), 1)

    def test_dependency_key_is_independent_of_gallery_data(self):
        tools = ['java21', 'android36']
        initial = dependency_key(self.repo, tools)
        (self.app / 'screenwalk-fixtures.json').write_text('{}')
        self.assertEqual(initial, dependency_key(self.repo, tools))
        self.assertNotEqual(initial, dependency_key(self.repo, ['java17', 'android36']))
        (self.app / 'libs.versions.toml').write_text('compose = "new"')
        self.assertNotEqual(initial, dependency_key(self.repo, tools))

    def test_invalidation(self):
        self.assertNotEqual(self.key(), self.key('other-sdk'))
        for f in (self.app / 'theme.dart', self.repo / 'shared.kt', self.app / 'gradle.properties',
                  self.app / 'screenwalk-fixtures.json', self.out / 'fixtures.json',
                  self.generator / 'pack.py', self.repo.parent / 'action.yml'):
            before = self.key()
            f.write_text('new')
            self.assertNotEqual(before, self.key(), f)
        for name in ('DEFINES', 'LIGHT_PREFS', 'PREFS', 'MODULE', 'SIZES', 'ROUTES', 'FAULT_START', 'SCREENWALK_SCENARIOS', 'ASSET_WAIT_MS', 'CAPTURE_TIME'):
            before = self.key()
            with patch.dict(os.environ, {name: 'changed'}):
                self.assertNotEqual(before, self.key())
        (self.app / 'external').symlink_to(self.out)
        self.assertIsNone(self.key())

    def archive(self, partial=0, mode='full'):
        path = self.out / 'gallery.zip'
        with zipfile.ZipFile(path, 'w') as archive:
            archive.writestr('gallery.json', json.dumps({'screens': [{'shots': [{'file': 'a.png'}]}]}))
            archive.writestr('a.png', b'fixture')
        report = dict(rendered=1, routes=1, entries=1, pictures=1, schemaVersion=1,
                      galleryBytes=path.stat().st_size, reducedToOneSize=False, generatorSeconds=20,
                      performance=dict(mode=mode),
                      states=dict(full=dict(partial=partial, sharedErrors=0, verdicts={'ok': 1})))
        (self.out / 'report.json').write_text(json.dumps(report))

    def test_exact_replay_and_corruption(self):
        self.archive()
        self.assertTrue(store(self.out, self.cache, self.key()))
        self.assertFalse(restore(self.hit, self.cache, self.key('changed')))
        self.assertTrue(restore(self.hit, self.cache, self.key()))
        self.assertEqual(digest(self.out / 'gallery.zip'), digest(self.hit / 'gallery.zip'))
        self.assertTrue(json.loads((self.hit / 'report.json').read_text())['performance']['reused'])
        for name in ('gallery.zip', 'report.json', 'index.json'):
            store(self.out, self.cache, self.key())
            (self.cache / name).write_bytes(b'broken')
            self.assertFalse(restore(self.hit, self.cache, self.key()))

    def test_independent_gallery_comparison(self):
        self.archive()
        first = self.out / 'gallery.zip'
        second = self.out / 'rebuilt.zip'
        check_builds(compare_builds(first, first), fixed_time=True)
        second.write_bytes(first.read_bytes())
        with zipfile.ZipFile(second, 'a') as archive:
            archive.comment = b'changed metadata'
        result = compare_builds(first, second)
        self.assertEqual(result['identicalPictures'], 1)
        check_builds(result, fixed_time=False)
        with self.assertRaisesRegex(ValueError, 'ZIP differs'):
            check_builds(result, fixed_time=True)
        with zipfile.ZipFile(first) as original, zipfile.ZipFile(second, 'w') as rebuilt:
            rebuilt.writestr('gallery.json', original.read('gallery.json'))
            rebuilt.writestr('a.png', b'changed pixels')
        result = compare_builds(first, second)
        self.assertEqual(result['changedPictures'], ['a.png'])
        with self.assertRaisesRegex(ValueError, 'PNGs differ'):
            check_builds(result, fixed_time=True)
        with zipfile.ZipFile(second, 'w') as rebuilt:
            rebuilt.writestr('gallery.json', '{}')
            rebuilt.writestr('b.png', b'fixture')
        result = compare_builds(first, second)
        self.assertEqual(result['missingPictures'], ['a.png'])
        self.assertEqual(result['addedPictures'], ['b.png'])
        with self.assertRaisesRegex(ValueError, 'manifest'):
            check_builds(result, fixed_time=False)

    def test_partial_and_preview_are_not_cached(self):
        self.archive(partial=1)
        self.assertFalse(store(self.out, self.cache, self.key()))
        self.archive(mode='preview')
        self.assertFalse(store(self.out, self.cache, self.key()))

    def test_attempt_metrics(self):
        self.archive()
        (self.out / 'workers.tsv').write_text('capture 1.25 300\nretry-role 0.4 250\nretry-resume 0.5 350\n')
        with (self.out / 'workers.tsv').open('a') as stream:
            stream.write('elapsed-full 2 0\nelapsed-full 3 0\nelapsed-compression 1 0\n')
        finish(self.out, 1, 2)
        metrics = json.loads((self.out / 'report.json').read_text())['performance']
        self.assertEqual(metrics['elapsedSeconds'], {'full': 5, 'compression': 1})
        self.assertEqual(metrics['retries'], 2)
        self.assertEqual(metrics['retryReasons'], {'role': 1, 'resume': 1})
        self.assertEqual(metrics['stages']['retry']['peakRssKiB'], 350)
