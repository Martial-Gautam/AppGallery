"""Exact galleries and optional Flutter route dependency fingerprints."""
import datetime
import hashlib
import json
import os
from pathlib import Path
import platform
import shutil
import subprocess
import sys
import time
import zipfile

ROOT = Path(__file__).resolve().parent
SETTINGS = ('ENTRY', 'ABOUT', 'DEFINES', 'PREFS', 'LIGHT_PREFS', 'MODULE', 'SIZES',
            'ROUTES', 'TAP_SECONDS', 'LANG', 'TZ', 'JAVA_TOOL_OPTIONS', 'GRADLE_OPTS',
            'FAULT_START', 'SCREENWALK_SCENARIOS', 'ASSET_WAIT_MS', 'CAPTURE_TIME')
FILES = ('gallery.zip', 'report.json')


def digest(path):
    h = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            h.update(block)
    return h.hexdigest()


def fingerprint(app, repo, tools, fixtures, generator=ROOT, *, local=()):
    # Cover shared modules and assets outside the app directory. Never use
    # timestamps, dependency downloads, partial captures or compiled outputs.
    inputs = [tools, str(app.relative_to(repo)), {k: os.getenv(k, '') for k in SETTINGS}]
    if fixtures.is_file():
        inputs.append(digest(fixtures))
    for root in (repo, generator):
        files = []
        def unreadable(error):
            raise error
        for folder, dirs, names in os.walk(root, onerror=unreadable):
            dirs[:] = sorted(d for d in dirs if d not in ('.git', '.gradle', '.dart_tool', '__pycache__'))
            for d in list(dirs):
                directory = Path(folder) / d
                if directory.is_symlink():
                    return None
                if directory.parent.name == 'flutter' and d == 'ephemeral':
                    dirs.remove(d)
                elif d == 'build' and any((directory.parent / f).is_file() for f in
                                         ('pubspec.yaml', 'build.gradle', 'build.gradle.kts')):
                    dirs.remove(d)
            for name in sorted(names):
                path = Path(folder) / name
                if path.is_symlink() or not path.is_file():
                    return None
                value = None if root == repo and path in local else digest(path)
                files.append((str(path.relative_to(root)), value))
        inputs.append(files)
    inputs.append(digest(generator.parent / 'action.yml'))
    return hashlib.sha256(json.dumps(inputs, sort_keys=True).encode()).hexdigest()


def toolchain(android):
    tools = [platform.machine(), platform.freedesktop_os_release()['PRETTY_NAME']]
    if android:
        tools.append(subprocess.check_output(['java', '-version'], stderr=subprocess.STDOUT, text=True))
        sdk = Path(os.getenv('ANDROID_HOME') or os.getenv('ANDROID_SDK_ROOT') or '/nonexistent')
        tools.append(sorted(str(p.relative_to(sdk)) for group in ('platforms', 'build-tools') for p in (sdk / group).glob('*')))
    else:
        # First launch can bootstrap Dart. Keep that progress out of the JSON.
        subprocess.run(['flutter', '--version'], stdout=sys.stderr, check=True, timeout=300)
        info = json.loads(subprocess.check_output(['flutter', '--version', '--machine'], text=True, timeout=60))
        tools.append([info.get(k) for k in ('frameworkRevision', 'engineRevision', 'dartSdkVersion')])
        tools.append(subprocess.check_output(['pngquant', '--version'], text=True) if shutil.which('pngquant') else '')
    return tools


def dependency_key(repo, tools):
    # Dart only serves fixture replies. Its first-run bootstrap output varies
    # independently of the dependencies Gradle and Robolectric will download.
    deps = hashlib.sha256(json.dumps([tools, os.getenv('MODULE'), os.getenv('DEFINES')]).encode())
    for root in (repo, ROOT / 'android'):
        for path in sorted(root.rglob('*')):
            if path.is_file() and (path.name.endswith(('.gradle', '.gradle.kts', '.toml', '.lockfile', '.properties'))
                    or path.name in ('gradle-wrapper.jar', 'Fetch.kt') or 'buildSrc' in path.parts or 'build-logic' in path.parts):
                deps.update(json.dumps([str(path.relative_to(root)), digest(path)]).encode())
    return deps.hexdigest()


def pub_key(repo):
    deps = hashlib.sha256()
    for path in sorted(repo.rglob('pubspec*')):
        if path.name in ('pubspec.yaml', 'pubspec.lock', 'pubspec_overrides.yaml') and path.is_file():
            deps.update(json.dumps([str(path.relative_to(repo)), digest(path)]).encode())
    return deps.hexdigest()


def route_keys(app, repo, tools, out, android=False):
    if android:
        if os.getenv('SELECTIVE') == 'auto' and not (app/'.screenwalk/routes.json').exists():
            from kotlin_routes import discover as dependencies
        else:
            from compose_reuse import dependencies
        mapping = dependencies(app)
    elif os.getenv('SELECTIVE') == 'auto' and not (app/'.screenwalk/routes.json').exists():
        from discovery import discover_ast
        if not (app/'pubspec.lock').is_file() or os.getenv('SCREENWALK_SCENARIOS') == 'true':
            return
        mapping = discover_ast(app, os.getenv('ENTRY') or 'lib/main.dart')
    else:
        from selective import dependencies
        mapping = dependencies(app)
    if not mapping:
        return
    local = {app / f for f in mapping}
    family = fingerprint(app, repo, tools, out / 'fixtures.json', local=local)
    if family:
        data = dict(family=family, mapping=mapping, files={f: digest(app / f) for f in mapping})
        (out / 'route-inputs.json').write_text(json.dumps(data))
        print('routes=' + family)


def keys(out):
    app = Path.cwd()
    android = not (app / 'pubspec.yaml').is_file()
    repo = Path(subprocess.check_output(['git', 'rev-parse', '--show-toplevel'], text=True).strip())
    tools = toolchain(android)
    if os.getenv('CACHE_DEPS') == 'true':
        print('family=' + hashlib.sha256(json.dumps(tools).encode()).hexdigest())
        if android:
            print('deps=' + dependency_key(repo, tools))
        elif not os.getenv('PUB_CACHE') and not os.getenv('PUB_HOSTED_URL'):
            print('pub=' + pub_key(repo))
    if os.getenv('CAPTURE_MODE') == 'incremental':
        if android and (app / 'screenwalk-fixtures.json').is_file():
            tools.append(subprocess.check_output(['dart', '--version'], text=True).strip().splitlines()[-1])
        # Bound time-dependent content to one UTC day.
        tools.append(datetime.datetime.now(datetime.timezone.utc).date().isoformat())
        try:
            key = fingerprint(app, repo, tools, out / 'fixtures.json')
        except OSError:
            key = None
        if key:
            print('reuse=' + key)
            if os.getenv('SELECTIVE') in ('true', 'auto'):
                try:
                    route_keys(app, repo, tools, out, android)
                except (ValueError, OSError, IndexError, subprocess.SubprocessError):
                    print('Route map unavailable. Using normal capture.', file=sys.stderr)
        else:
            print('Inputs include links or unreadable files. Running full capture.', file=sys.stderr)


def complete(report):
    return (report['schemaVersion'] == 1 and report['rendered'] == report['routes'] > 0
            and not report['reducedToOneSize'] and 'full' in report['states']
            and all(not row['partial'] and not row['sharedErrors']
                    and set(row['verdicts']) <= {'ok', 'redirect'} for row in report['states'].values()))


def store(out, cache, key):
    report = json.loads((out / 'report.json').read_text())
    if not complete(report) or report['performance']['mode'] == 'preview':
        return False
    cache.mkdir(parents=True, exist_ok=True)
    for name in FILES:
        shutil.copyfile(out / name, cache / name)
    meta = dict(key=key, files={name: digest(cache / name) for name in FILES})
    (cache / 'index.json').write_text(json.dumps(meta))
    return True


def restore(out, cache, key):
    start = time.monotonic()
    try:
        meta = json.loads((cache / 'index.json').read_text())
        if meta['key'] != key or any(digest(cache / name) != meta['files'][name] for name in FILES):
            return False
        report = json.loads((cache / 'report.json').read_text())
        if not complete(report) or not 0 < (cache / 'gallery.zip').stat().st_size == report['galleryBytes'] <= 95_000_000:
            return False
        with zipfile.ZipFile(cache / 'gallery.zip') as z:
            screens = json.loads(z.read('gallery.json'))['screens']
            files = {s['file'] for page in screens for s in page['shots']}
            if (len(screens) != report['entries'] or len(files) != report['pictures']
                    or set(z.namelist()) != files | {'gallery.json'} or z.testzip()):
                return False
    except (OSError, ValueError, TypeError, KeyError, zipfile.BadZipFile):
        return False
    out.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(cache / 'gallery.zip', out / 'gallery.zip')
    seconds = round(time.monotonic() - start, 3)
    report['performance'] = dict(mode='incremental', reused=True, restoreSeconds=seconds,
                                 originalSeconds=report['generatorSeconds'], stages={}, retries=0, parallel=0)
    report['generatorSeconds'] = seconds
    (out / 'report.json').write_text(json.dumps(report, indent=2) + '\n')
    print(f"Reused verified gallery: {report['pictures']} pictures, {seconds}s restore")
    return True


if __name__ == '__main__':
    op, directory, *args = sys.argv[1:]
    out = Path(directory)
    if op == 'keys':
        keys(out)
    elif op == 'restore':
        sys.exit(0 if restore(out, Path(args[0]), args[1]) else 1)
    elif op == 'store':
        if not store(out, Path(args[0]), args[1]):
            print('Incomplete capture, skipping reuse')
    else:
        sys.exit('Unknown cache operation')
