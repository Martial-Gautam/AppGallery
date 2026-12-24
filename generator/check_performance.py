"""Compare independent clean and warm outputs, then replay the warm archive."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import zipfile

from compare_gallery import verify as compare_gallery
from release_gate import check_archive, check_report, require
from reuse import ROOT, digest, fingerprint, restore, store, toolchain


def compare_builds(first, second):
    with zipfile.ZipFile(first) as a, zipfile.ZipFile(second) as b:
        left, right = ({f for f in z.namelist() if f.endswith('.png')} for z in (a, b))
        changed = sorted(f for f in left & right if a.read(f) != b.read(f))
        return dict(identicalManifest=json.loads(a.read('gallery.json')) == json.loads(b.read('gallery.json')),
                    identicalPictures=len(left & right) - len(changed),
                    changedPictures=changed, missingPictures=sorted(left - right),
                    addedPictures=sorted(right - left), identicalZip=digest(first) == digest(second))


def check_builds(results, fixed_time):
    require(results['identicalManifest'], 'Warm manifest differs from clean full capture')
    require(not results['missingPictures'] and not results['addedPictures'], 'Warm picture inventory differs')
    if fixed_time:
        require(not results['changedPictures'], f"Fixed-time PNGs differ: {results['changedPictures'][:5]}")
        require(results['identicalZip'], 'Fixed-time ZIP differs despite matching pictures')


def verify(sample, app, cold):
    baseline = json.loads((ROOT / 'release_baselines.json').read_text())[sample]
    android = sample != 'Wardline'
    os.chdir(app)
    repo = Path(subprocess.check_output(['git', 'rev-parse', '--show-toplevel'], text=True).strip())
    tools = toolchain(android)
    capture = ROOT / ('android/make.sh' if android else 'make.sh')
    os.environ.update(CAPTURE_MODE='incremental', DEPENDENCY_CACHE='warm-workspace',
                      SIZES='412x915x1 360x640x1 800x1280x1 915x412x1 412x915x2')
    with tempfile.TemporaryDirectory() as tmp:
        warm, cache, hit = (Path(tmp) / name for name in ('warm', 'cache', 'hit'))
        subprocess.run([capture, app, warm], check=True)
        results = compare_builds(cold / 'gallery.zip', warm / 'gallery.zip')
        benchmark = cold / 'benchmark.json'
        benchmark.write_text(json.dumps(results, indent=2) + '\n')
        check_builds(results, not android and bool(os.getenv('CAPTURE_TIME')))
        comparison = compare_gallery(sample, warm)
        results['warmChangedPictures'] = len(comparison['changed'])
        for name, directory in [('initial', cold), ('warm', warm)]:
            report = json.loads((directory / 'report.json').read_text())
            check_report(report, baseline)
            check_archive(directory / 'gallery.zip', report, baseline)
            perf = report['performance']
            require(not perf['reused'] and not perf.get('selective'), 'Expected independent builds')
            require(perf['stages']['capture']['peakRssKiB'] > 0, 'Missing capture RSS')
            results[name] = dict(seconds=report['generatorSeconds'], **perf)
        key = fingerprint(app, repo, tools, warm / 'fixtures.json')
        require(key and store(warm, cache, key), 'Warm capture is not eligible for reuse')
        replay_key = fingerprint(app, repo, tools, hit / 'fixtures.json')
        require(replay_key == key and restore(hit, cache, replay_key), 'Incremental replay missed')
        require(digest(hit / 'gallery.zip') == digest(warm / 'gallery.zip'), 'Incremental ZIP differs')
        results['hit'] = json.loads((hit / 'report.json').read_text())['performance']
        benchmark.write_text(json.dumps(results, indent=2) + '\n')
        print(f"{sample}: {results['initial']['seconds']}s initial, {results['warm']['seconds']}s warm, "
              f"{results['hit']['restoreSeconds']}s verified restore")


if __name__ == '__main__':
    verify(sys.argv[1], Path(sys.argv[2]).resolve(), Path(sys.argv[3]).resolve())
