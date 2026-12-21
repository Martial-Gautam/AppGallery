"""Check only the pinned reference jobs. Never apply sample thresholds to user apps."""
import argparse
import json
import pathlib
import platform
import re
import subprocess
import zipfile

ROOT = pathlib.Path(__file__).resolve().parent
LIMIT = 95_000_000


def require(ok, message):
    if not ok:
        raise ValueError(message)


def variant(shot):
    return '{state}/{theme}/{width:g}x{height:g}x{textScale:g}/{locale}'.format(**shot)


def misses(coverage):
    result = set()
    for item in coverage['needsHelp']:
        reason = item['reason']
        lines = re.fullmatch(r'did not open: lines? ([0-9, ]+)', reason)
        for cause in lines[1].split(', ') if lines else [reason]:
            result.add(f"{item['screen']} | {cause}")
    return result


def check_manifest(manifest, report, baseline):
    screens = manifest['screens']
    entries = {s['id']: s for s in screens}
    require(len(entries) == len(screens) == report['entries'], 'Duplicate or miscounted entries')
    pages = sum(s['group'] == 'Screens' for s in screens)
    require(pages == manifest['coverage']['rendered'] == report['rendered'], 'Incorrect page count')
    for key, (route, group, layout) in baseline['entries'].items():
        page = entries.get(key)
        require(page and (page['route'], page['group']) == (route, group), f'Lost or changed entry {key}')
        lost = set(baseline['layouts'][layout]) - {variant(s) for s in page['shots']}
        require(not lost, f'Lost variants for {key}: {sorted(lost)}')
    new = misses(manifest['coverage']) - set(baseline['misses'])
    require(not new, f'New unresolved routes or popup sites: {sorted(new)}')


def check_archive(path, report, baseline):
    size = path.stat().st_size
    require(0 < size <= LIMIT and size == report['galleryBytes'], 'ZIP size exceeds target or disagrees with report')
    with zipfile.ZipFile(path) as archive:
        names = archive.namelist()
        require(len(set(names)) == len(names), 'Duplicate ZIP members')
        manifest = json.loads(archive.read('gallery.json'))
        check_manifest(manifest, report, baseline)
        shots = [s for page in manifest['screens'] for s in page['shots']]
        files = {s['file'] for s in shots}
        require(set(names) == files | {'gallery.json'} and len(files) == report['pictures'], 'Incorrect ZIP inventory')
        for name in files:
            require(re.fullmatch(r'shots/[\w-]+/[^/\\]+\.png', name), 'Invalid image path')
            with archive.open(name) as image:
                require(image.read(8) == b'\x89PNG\r\n\x1a\n', 'Invalid PNG')
        require(archive.testzip() is None, 'Corrupt archive')


def check_report(report, baseline):
    require(report['schemaVersion'] == 1 and report['reducedToOneSize'] is False, 'Invalid report or size reduction')
    require(report['popupSites']['opened'] >= baseline['opened'], 'Lost popup coverage')
    require(report['popupSites']['total'] >= baseline['total'], 'Popup sites disappeared')
    require(report['openInAllSignedInStates'] >= baseline['allStates'], 'Lost signed-in coverage')
    for state, minimum in baseline['ok'].items():
        row = report['states'][state]
        require(row['partial'] == 0 and row['verdicts'].get('ok', 0) >= minimum, f'Incomplete {state} capture')
    if 'changed' in baseline:
        counts = report['fullVsEmpty']
        require(counts['comparable'] - counts['sameText'] >= baseline['changed'], 'Lost Full/Empty differences')


def timing(measurement, baseline, previous=None):
    for field in ('runner', 'revision'):
        require(measurement[field] == baseline[field], f'Unexpected {field}, refresh baseline separately')
    def slow(row):
        require(row['seconds'] > 0, 'Missing generator duration')
        return row['seconds'] * 5 > baseline['seconds'] * 6
    if previous is not None:
        for field in ('sample', 'runner', 'revision', 'candidate'):
            require(previous[field] == measurement[field], f'Cannot compare different {field}')
        require(previous['attempt'] != measurement['attempt'], 'Repeated measurement requires independent runs')
        require(not (slow(previous) and slow(measurement)), 'Repeated generator slowdown over 20%, investigate before release')
    return slow(measurement)


def git(directory, ref):
    return subprocess.check_output(['git', '-C', directory, 'rev-parse', ref], text=True).strip()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('sample')
    parser.add_argument('checkout', type=pathlib.Path)
    parser.add_argument('out', type=pathlib.Path)
    parser.add_argument('--attempt', required=True)
    parser.add_argument('--previous', type=pathlib.Path)
    args = parser.parse_args()
    baseline = json.loads((ROOT / 'release_baselines.json').read_text())[args.sample]
    report = json.loads((args.out / 'report.json').read_text())
    revision = git(args.checkout, 'HEAD')
    if args.sample == 'RouteChecks':
        revision += '+' + git(ROOT, 'HEAD:generator/android/fixture')
    os = platform.freedesktop_os_release()
    runner = f"{os['ID']}-{os['VERSION_ID']}-{platform.machine()}"
    measurement = dict(sample=args.sample, revision=revision, runner=runner, candidate=git(ROOT, 'HEAD'),
                       attempt=args.attempt, seconds=report['generatorSeconds'])
    check_report(report, baseline)
    check_archive(args.out / 'gallery.zip', report, baseline)
    previous = json.loads(args.previous.read_text()) if args.previous else None
    slow = timing(measurement, baseline, previous)
    (args.out / 'measurement.json').write_text(json.dumps(measurement, indent=2) + '\n')
    print(f"{args.sample}: {report['entries']} entries, {report['pictures']} pictures, {report['galleryBytes']} bytes")
    print(f"Generator: {measurement['seconds']}s, Phase 4: {baseline['seconds']}s on {runner}")
    if slow and not previous:
        print('::warning::Generator over 20% slower. Repeat on a fresh runner before releasing.')


if __name__ == '__main__':
    main()
