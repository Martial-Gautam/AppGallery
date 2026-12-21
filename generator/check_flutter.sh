#!/bin/bash
# Small end-to-end regression for a synchronous main, including the ZIP contract.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/app/lib"
cat >"$work/app/pubspec.yaml" <<'YAML'
name: capture_check
environment:
  sdk: '>=3.8.0 <4.0.0'
dependencies:
  flutter:
    sdk: flutter
  go_router: 14.8.1
dev_dependencies:
  flutter_test:
    sdk: flutter
YAML
cat >"$work/app/lib/main.dart" <<'DART'
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

void main() => runApp(MaterialApp.router(routerConfig: GoRouter(routes: [
  GoRoute(path: '/', builder: (context, state) => Scaffold(
    body: Center(child: TextButton(
      onPressed: () => showDialog(
        context: context,
        builder: (_) => const AlertDialog(title: Text('Hello')),
      ),
      child: const Text('Open'),
    )),
  )),
  GoRoute(path: '/about', builder: (_, __) =>
    const Scaffold(body: Center(child: Text('About')))),
])));
DART
PARALLEL=2 SIZES='412x915x1 360x640x1' TAP_SECONDS=5 "$here/make.sh" "$work/app" "$work/out"
python3 - "$work/out" <<'PY'
import json, pathlib, sys, zipfile
out = pathlib.Path(sys.argv[1])
report = json.loads((out / 'report.json').read_text())
assert report['schemaVersion'] == 1 and report['rendered'] == 2
assert report['popupSites'] == {'opened': 1, 'total': 1}
for state in ('full', 'empty', 'error', 'loading', 'offline', 'signedOut', 'full_light'):
    assert report['states'][state]['verdicts'] == {'ok': 2}, state
    assert json.loads((out / state / 'root.json').read_text())['schemaVersion'] == 1
with zipfile.ZipFile(out / 'gallery.zip') as archive:
    screens = json.loads(archive.read('gallery.json'))['screens']
    assert [(s['route'], s['group']) for s in screens] == [('/', 'Screens'), ('/about', 'Screens'), ('/', 'Popups')]
    files = {shot['file'] for screen in screens for shot in screen['shots']}
    assert len(files) == report['pictures'] == 21
    assert set(archive.namelist()) == files | {'gallery.json'}
    assert archive.testzip() is None
PY
