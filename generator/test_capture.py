"""Compatibility tests for capture producers, scoring and the public archive."""
import contextlib
import io
import json
from pathlib import Path
import tempfile
import time
import unittest
from zipfile import ZipFile

from capture import read
from pack import main
from score import score


class CaptureTest(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.out = Path(work.name)
        self.file = self.out / 'full/root.json'
        self.file.parent.mkdir()
        (self.out / 'paths.txt').write_text('/')
        (self.out / 'pubspec.yaml').write_text('name: demo\nversion: 1.0+2')
        self.shot = dict(view='412x915x1', file='root.png', colors=20, bright=.7, errors=[], errorWidgets=0)
        self.popup = dict(id='direct', name=None, page=False, texts=['Popup'], places=['Main.kt:15'],
                          shots=[dict(self.shot, file='dialog.png')])
        self.row = dict(path='/', target='/', landed='/', texts=['Private text'], shots=[self.shot],
                        popups=[], requests=['private request'], opened=[], reached=True)
        for name in ('root.png', 'dialog.png'):
            (self.file.parent / name).write_bytes((Path(__file__).parent / 'sample.png').read_bytes())

    def save(self, **changes):
        self.file.write_text(json.dumps(dict(self.row, **changes)))

    def pack(self):
        with contextlib.redirect_stdout(io.StringIO()):
            main(self.out, self.out, int(time.time()))
        with ZipFile(self.out / 'gallery.zip') as archive:
            return {name: archive.read(name) for name in archive.namelist()}

    def test_legacy_and_versioned_archives_match(self):
        self.save(popups=[self.popup])
        legacy = self.pack()
        self.save(schemaVersion=1, popups=[self.popup], extra='future extension')
        self.assertEqual(self.pack(), legacy)
        self.assertEqual(set(legacy), {'gallery.json', 'shots/full/root.png', 'shots/full/dialog.png'})
        manifest = json.loads(legacy['gallery.json'])
        self.assertEqual([entry['group'] for entry in manifest['screens']], ['Screens', 'Popups'])
        self.assertEqual(manifest['coverage'], dict(rendered=1, needsHelp=[]))
        raw = (self.out / 'report.json').read_text()
        self.assertNotIn('private', raw.lower())
        report = json.loads(raw)
        self.assertEqual(report['galleryBytes'], (self.out / 'gallery.zip').stat().st_size)
        self.assertEqual(report['pictures'], 2)
        self.assertEqual(report['entries'], 2)
        self.assertGreaterEqual(report['generatorSeconds'], 0)

    def test_popup_evidence_requires_valid_images_and_deduplicates(self):
        (self.out / 'lib').mkdir()
        (self.out / 'lib/main.dart').write_text('showDialog();\nshowMenu();\n')
        good = dict(self.popup, callers=['lib/main.dart:1'])
        bad = dict(self.popup, id='bad', callers=['lib/main.dart:2'],
                   shots=[dict(self.shot, errorWidgets=1)])
        self.save(popups=[good, dict(good, id='again'), bad])
        screens = json.loads(self.pack()['gallery.json'])['screens']
        self.assertEqual(len(screens), 2)
        report = json.loads((self.out / 'report.json').read_text())
        self.assertEqual(report['popupSites'], {'opened': 1, 'total': 2})
        self.assertEqual([r['status'] for r in report['popupResults']], ['captured', 'unresolved'])
        self.save(popups=[dict(good, callers=['bad'])])
        with self.assertRaisesRegex(ValueError, 'callers'):
            self.pack()

    def test_direct_opener_has_no_page_shot(self):
        self.save()
        path = '+0..openDialog'
        (self.out / 'openers.txt').write_text(path + '\n')
        (self.file.parent / '_0..openDialog.json').write_text(json.dumps(
            dict(self.row, path=path, shots=[], popups=[self.popup])))
        screens = json.loads(self.pack()['gallery.json'])['screens']
        self.assertEqual(screens[1]['id'], '0..openDialog__direct')

    def test_android_metadata_and_theme_stay_out_of_flutter(self):
        (self.out / 'android.json').write_text(json.dumps(dict(name='Sample News', version='2.0')))
        self.save(schemaVersion=1, shots=[dict(self.shot, theme='Light')])
        flutter = json.loads(self.pack()['gallery.json'])
        self.assertEqual(flutter['app'], dict(name='Demo', version='1.0'))
        self.assertEqual(flutter['screens'][0]['shots'][0]['theme'], 'Dark')
        (self.out / 'pubspec.yaml').unlink()
        self.save(schemaVersion=1, shots=[dict(self.shot, theme='Light'), dict(self.shot, theme='Dark', file='dialog.png')])
        with contextlib.redirect_stdout(io.StringIO()):
            main(self.out, self.out, android=True)
        with ZipFile(self.out / 'gallery.zip') as archive:
            manifest = json.loads(archive.read('gallery.json'))
        self.assertEqual(manifest['app'], dict(name='Sample News', version='2.0'))
        shots = manifest['screens'][0]['shots']
        self.assertEqual([s['theme'] for s in shots], ['Light', 'Dark'])
        self.assertIs(type(shots[0]['width']), int)
        self.assertIs(type(shots[0]['height']), int)

    def test_android_requires_explicit_theme(self):
        self.save(schemaVersion=1)
        with contextlib.redirect_stdout(io.StringIO()), self.assertRaisesRegex(ValueError, 'theme'):
            main(self.out, self.out, android=True)

    def test_malformed_records(self):
        for field, changes in [
            ('schemaVersion', dict(schemaVersion=2)), ('schemaVersion', dict(schemaVersion=True)),
            ('shots', dict(shots=[])), ('path', dict(path='/other')),
            ('view', dict(shots=[dict(self.shot, view='0x900x1')])),
            ('file', dict(shots=[dict(self.shot, file='../root.png')])),
            ('places', dict(popups=[dict(self.popup, places=['Main.kt'])])),
            ('file', dict(popups=[dict(self.popup, shots=[dict(self.shot, file='missing.png')])])),
        ]:
            with self.subTest(field=field), self.assertRaisesRegex(ValueError, 'full/root.json.*' + field):
                self.save(**changes)
                self.pack()
        self.file.write_text('{')
        with self.assertRaisesRegex(ValueError, 'invalid capture JSON'):
            read(self.file)
        self.row.pop('shots')
        self.save()
        with self.assertRaisesRegex(ValueError, 'regenerate'):
            read(self.file)

    def test_partial_missing_and_failed(self):
        self.save(done=False, seconds=7)
        data = {('full', '/'): read(self.file)}
        for route, code in [('/timeout', 124), ('/crash', 1)]:
            self.file.write_text(json.dumps(dict(schemaVersion=1, path=route, failed=code)))
            data['full', route] = read(self.file)
        self.save(path='/closed', landed=None)
        data['full', '/closed'] = read(self.file)
        with contextlib.redirect_stdout(io.StringIO()):
            report = score(['/', '/timeout', '/crash', '/closed'], ['full', 'empty'], data)
        state = report['states']['full']
        self.assertEqual(state['verdicts'], dict(ok=1, hang=1, crash=1, redirect=1))
        self.assertEqual((state['partial'], state['tapSeconds']), (1, 7))
        self.assertEqual(report['states']['empty']['verdicts'], dict(missing=4))
        self.assertEqual(report['fullVsEmpty']['comparable'], 0)

    def test_coverage_gate(self):
        self.save()
        (self.out / 'paths.txt').write_text('/\n/second\n/third')
        with self.assertRaisesRegex(SystemExit, 'Fewer than half'):
            self.pack()
        report = json.loads((self.out / 'report.json').read_text())
        self.assertEqual(report['states']['full']['verdicts']['missing'], 2)
