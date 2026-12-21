import json
import pathlib
import tempfile
import unittest
import zipfile

from release_gate import ROOT, LIMIT, check_archive, check_manifest, check_report, timing


class ReleaseGate(unittest.TestCase):
    def setUp(self):
        self.base = json.loads((ROOT / 'release_baselines.json').read_text())['JetNews']
        self.manifest = {'coverage': {'rendered': 7, 'needsHelp': []}, 'screens': []}
        for key, (route, group, layout) in self.base['entries'].items():
            shots = []
            for look in self.base['layouts'][layout]:
                state, theme, size, locale = look.split('/')
                w, h, scale = map(float, size.split('x'))
                shots.append(dict(state=state, theme=theme, width=w, height=h, textScale=scale,
                                  locale=locale, file=f'shots/full/{key}-{len(shots)}.png'))
            self.manifest['screens'].append(dict(id=key, group=group, route=route, shots=shots))
        self.report = dict(entries=8, rendered=7, pictures=13, popupSites=dict(opened=0, total=0),
                           schemaVersion=1, reducedToOneSize=False, openInAllSignedInStates=7,
                           states={'full': dict(partial=0, verdicts={'ok': 7})})
        check_manifest(self.manifest, self.report, self.base)
        check_report(self.report, self.base)

    def test_replaced_popup_at_same_count(self):
        self.manifest['screens'][-1]['id'] = 'replacement'
        with self.assertRaisesRegex(ValueError, 'Lost or changed'):
            check_manifest(self.manifest, self.report, self.base)

    def test_lost_variant(self):
        self.manifest['screens'][0]['shots'].pop()
        with self.assertRaisesRegex(ValueError, 'Lost variants'):
            check_manifest(self.manifest, self.report, self.base)

    def test_new_missed_popup(self):
        self.manifest['coverage']['needsHelp'].append(dict(screen='Popups in sample', reason='did not open: lines 1, 2'))
        self.base['misses'] = ['Popups in sample | 1']
        with self.assertRaisesRegex(ValueError, 'New unresolved'):
            check_manifest(self.manifest, self.report, self.base)

    def test_incomplete_state(self):
        self.report['states']['full']['partial'] = 1
        with self.assertRaisesRegex(ValueError, 'Incomplete'):
            check_report(self.report, self.base)

    def test_size_and_inventory(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp) / 'gallery.zip'
            with zipfile.ZipFile(path, 'w') as z:
                z.writestr('gallery.json', json.dumps(self.manifest))
            self.report['galleryBytes'] = path.stat().st_size
            with self.assertRaisesRegex(ValueError, 'inventory'):
                check_archive(path, self.report, self.base)
            with path.open('ab') as f:
                f.truncate(LIMIT + 1)
            self.report['galleryBytes'] = LIMIT + 1
            with self.assertRaisesRegex(ValueError, 'size'):
                check_archive(path, self.report, self.base)

    def test_slowdown_requires_repetition_and_matching_inputs(self):
        self.base['seconds'] = 100
        row = dict(runner=self.base['runner'], revision=self.base['revision'], candidate='a',
                   sample='JetNews', attempt='1', seconds=121)
        self.assertTrue(timing(row, self.base))
        self.assertFalse(timing(dict(row, attempt='2', seconds=120), self.base, row))
        with self.assertRaisesRegex(ValueError, 'Repeated generator'):
            timing(dict(row, attempt='2'), self.base, row)
        for field in ('runner', 'revision', 'candidate', 'sample'):
            with self.assertRaisesRegex(ValueError, field):
                timing(row, self.base, dict(row, **{field: 'other'}))
        with self.assertRaisesRegex(ValueError, 'independent'):
            timing(row, self.base, row)
