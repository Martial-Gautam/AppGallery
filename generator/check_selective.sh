#!/bin/bash
# Compare a local edit with independent clean capture, including popup records.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
app=$work/app
mkdir -p "$app/lib" "$app/.screenwalk"
cd "$app"
git init -q
cat >pubspec.yaml <<'YAML'
name: selective_fixture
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
cat >lib/main.dart <<'DART'
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'about.dart' as about;

const DateTime Function() clock = DateTime.now;
void main() => runApp(MaterialApp.router(routerConfig: GoRouter(routes: [
  GoRoute(path: '/', builder: (context, state) => Scaffold(
    body: Center(child: TextButton(
      onPressed: () => showDialog(context: context, builder: (_) => const AlertDialog(title: Text('Hello'))),
      child: Text(clock() == DateTime.now() ? 'Open ${clock().toUtc().toIso8601String()}' : 'Clock mismatch'),
    )),
  )),
  GoRoute(path: '/about', builder: (_, __) => const Scaffold(body: Center(child: Text('About'))), routes: [
    GoRoute(path: 'info', builder: (_, __) => const Scaffold(body: Center(child: Text(about.label)))),
  ]),
])));
DART
echo "export 'label.dart';" >lib/about.dart
echo "const label = 'Before';" >lib/label.dart
flutter pub get --offline || flutter pub get
export CAPTURE_MODE=incremental SELECTIVE=auto SCREENWALK_SCENARIOS=false
export CAPTURE_TIME=2025-01-15T12:00:00Z
cp lib/main.dart "$work/original.dart"
export PARALLEL=2 SIZES=412x915x1 TAP_SECONDS=4 ROUTE_ARCHIVE=$work/cache/routes.zip
capture() {
  mkdir "$work/$1"
  python3 "$here/reuse.py" keys "$work/$1" >"$work/$1/keys"
  bash "$here/make.sh" "$app" "$work/$1"
  cmp "$work/original.dart" lib/main.dart
  grep -q '2025-01-15T12:00:00.000Z' "$work/$1/full/root.json"
}
capture before
test -s "$ROUTE_ARCHIVE"
echo "const label = 'After';" >lib/label.dart
capture partial
export SELECTIVE=false
unset ROUTE_ARCHIVE
capture clean
python3 - "$work" <<'PY'
import json, pathlib, sys, zipfile
root = pathlib.Path(sys.argv[1])
def perf(name):
    return json.loads((root/name/'report.json').read_text())['performance']
assert perf('partial')['selective'] == dict(reusedRoutes=2, refreshedRoutes=1)
assert perf('partial')['stages']['capture']['calls'] < perf('clean')['stages']['capture']['calls']
assert (root/'partial/gallery.zip').read_bytes() == (root/'clean/gallery.zip').read_bytes()
with zipfile.ZipFile(root/'before/gallery.zip') as a, zipfile.ZipFile(root/'partial/gallery.zip') as b, zipfile.ZipFile(root/'clean/gallery.zip') as c:
    assert set(b.namelist()) == set(c.namelist())
    assert 'shots/full_light/root@412x915x1.png' in b.namelist()
    assert 'shots/full/root@412x915x1.png' in b.namelist()
    assert all(b.read(f) == c.read(f) for f in c.namelist())
    assert any(a.read(f) != b.read(f) for f in b.namelist() if '/about.info@' in f)
    print('Selective edit matches a clean gallery, including all pictures and popups')
PY
