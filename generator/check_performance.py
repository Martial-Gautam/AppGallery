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
        results = {}
        comparison = compare_gallery(sample, warm)
        results['warmChangedPictures'] = len(comparison['changed'])
        for name, directory in [('initial', cold), ('warm', warm)]:
            report = json.loads((directory / 'report.json').read_text())
            check_report(report, baseline)
            check_archive(directory / 'gallery.zip', report, baseline)
            perf = report['performance']
            require(perf['stages']['capture']['peakRssKiB'] > 0, 'Missing capture RSS')
            results[name] = dict(seconds=report['generatorSeconds'], **perf)
        with zipfile.ZipFile(cold / 'gallery.zip') as a, zipfile.ZipFile(warm / 'gallery.zip') as b:
            require(json.loads(a.read('gallery.json')) == json.loads(b.read('gallery.json')),
                    'Warm manifest differs from clean full capture')
            results['identicalPictures'] = sum(a.read(f) == b.read(f) for f in a.namelist() if f.endswith('.png'))
        key = fingerprint(app, repo, tools, warm / 'fixtures.json')
        require(key and store(warm, cache, key), 'Warm capture is not eligible for reuse')
        replay_key = fingerprint(app, repo, tools, hit / 'fixtures.json')
        require(replay_key == key and restore(hit, cache, replay_key), 'Incremental replay missed')
        require(digest(hit / 'gallery.zip') == digest(warm / 'gallery.zip'), 'Incremental ZIP differs')
        results['hit'] = json.loads((hit / 'report.json').read_text())['performance']
        (cold / 'benchmark.json').write_text(json.dumps(results, indent=2) + '\n')
        print(f"{sample}: {results['initial']['seconds']}s initial, {results['warm']['seconds']}s warm, "
              f"{results['hit']['restoreSeconds']}s verified restore")


if __name__ == '__main__':
    verify(sys.argv[1], Path(sys.argv[2]).resolve(), Path(sys.argv[3]).resolve())
