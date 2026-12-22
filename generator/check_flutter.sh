#!/bin/bash
# Small end-to-end regression for a synchronous main, including the ZIP contract.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
dart "$here/check_fixtures.dart"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/app/lib"
cp -R "$here/android/fixture/"{supabase,screenwalk-fixtures.json} "$work/app/"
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
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

Future<String> library() async {
  final request = await HttpClient().getUrl(Uri.parse('https://sample.invalid/rest/v1/books?select=id,authors(name)'));
  final response = await request.close();
  if (response.statusCode != 200) return 'Unavailable';
  final rows = jsonDecode(await response.transform(utf8.decoder).join()) as List;
  return rows.isEmpty ? 'No books' : "${rows.length} books by ${rows.first['authors']['name']}";
}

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
    Scaffold(body: Center(child: FutureBuilder<String>(
      future: library(),
      builder: (_, snapshot) => Text(snapshot.data ?? (snapshot.hasError ? 'Unavailable' : 'Please wait')),
    )))),
])));
DART
PARALLEL=2 SIZES='412x915x1 360x640x1' TAP_SECONDS=5 "$here/make.sh" "$work/app" "$work/out"
python3 - "$work/out" <<'PY'
import json, pathlib, sys, zipfile
out = pathlib.Path(sys.argv[1])
report = json.loads((out / 'report.json').read_text())
assert report['schemaVersion'] == 1 and report['rendered'] == 2
assert report['popupSites'] == {'opened': 1, 'total': 1}
assert report['fullVsEmpty'] == {'comparable': 2, 'sameText': 1}
for mode, title in [('full', '3 books by Ada'), ('empty', 'No books')]:
    assert title in json.loads((out / mode / 'about.json').read_text())['texts']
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
CAPTURE_MODE=preview PARALLEL=2 SIZES='412x915x1 360x640x1' TAP_SECONDS=5 "$here/make.sh" "$work/app" "$work/preview"
python3 - "$work/preview" <<'PY'
import json, pathlib, sys, zipfile
out = pathlib.Path(sys.argv[1])
report = json.loads((out / 'report.json').read_text())
assert report['performance']['mode'] == 'preview' and set(report['states']) == {'full'}
assert report['rendered'] == 2 and report['pictures'] == 3
with zipfile.ZipFile(out / 'gallery.zip') as archive:
    for screen in json.loads(archive.read('gallery.json'))['screens']:
        assert [(s['state'], s['width']) for s in screen['shots']] == [('Full', 412)]
PY

# The form exists only after the lazy list builds its last row. The second
# dialog needs both the choice and text, and cannot be opened directly.
cat >"$work/app/lib/main.dart" <<'DART'
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

void main() => runApp(MaterialApp.router(routerConfig: GoRouter(routes: [
  GoRoute(path: '/', builder: (context, state) => Scaffold(
    body: ListView.builder(
      itemCount: 80,
      itemExtent: 100,
      itemBuilder: (_, i) => i < 79 ? Text('Row $i') : TextButton(
        child: const Text('Open form'),
        onPressed: () {
          var chosen = false, name = '';
          showDialog<void>(
            context: context,
            builder: (dialog) => StatefulBuilder(builder: (_, update) => AlertDialog(
              content: Column(mainAxisSize: MainAxisSize.min, children: [
                Checkbox(value: chosen, onChanged: (v) => update(() => chosen = v!)),
                TextField(onChanged: (s) => update(() => name = s)),
                TextButton(
                  onPressed: chosen && name.isNotEmpty ? () => showDialog<void>(
                    context: dialog,
                    builder: (_) => const AlertDialog(title: Text('Confirmed')),
                  ) : null,
                  child: const Text('Continue'),
                ),
              ]),
            )),
          );
        },
      ),
    ),
  )),
])));
DART
CAPTURE_MODE=preview TAP_SECONDS=12 "$here/make.sh" "$work/app" "$work/nested"
python3 - "$work/nested" <<'PY'
import json, pathlib, sys
out = pathlib.Path(sys.argv[1])
page = json.loads((out / 'full/root.json').read_text())
assert page['done'] and page['seconds'] <= 13
assert any('Confirmed' in p['texts'] for p in page['popups']), (page.get('tapped'), page.get('printed'))
report = json.loads((out / 'report.json').read_text())
assert report['popupSites'] == {'opened': 2, 'total': 2}, report
assert report['pictures'] == 3
PY
