// Opens one route (ONLY) in one state (MODE) and saves its picture and verdict
// under OUT. With no ONLY it just lists the routes. The app-specific parts are
// the import of main() and the Roboto paths.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:aangan_app/main.dart' as app;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'harness.dart';
import 'schema.dart';
import 'world.dart';

final env = Platform.environment;

List<String> paths(List<RouteBase> routes, [String parent = '']) => [
  for (final r in routes) ...[
    if (r is GoRoute) _join(parent, r.path),
    ...paths(r.routes, r is GoRoute ? _join(parent, r.path) : parent),
  ],
];
String _join(String a, String b) => b.startsWith('/') ? b : '${a == '/' ? '' : a}/$b';

void main() {
  SpikeBinding();
  final mode = Mode.values.byName(env['MODE'] ?? 'empty');
  final only = env['ONLY'] ?? '';
  final out = Directory('${env['OUT']}/${mode.name}')..createSync(recursive: true);

  testWidgets('gallery', (tester) async {
    final errors = <String>[];
    final original = FlutterError.onError;
    FlutterError.onError = (d) {
      final at = '${d.stack}'.split('\n').where((l) => l.contains('package:${env['APP_NAME']}/')).firstOrNull;
      errors.add('${d.exceptionAsString().split('\n').first}${at == null ? '' : ' at ${at.trim()}'}');
    };
    final printed = <String>[];
    final originalPrint = debugPrint;
    debugPrint = (m, {wrapWidth}) => printed.add('$m');

    final net = FakeNet(mode, World(Schema.load('supabase/migrations'), env['FIXTURES']));
    HttpOverrides.global = net;
    // PREFS is what the app has stored on the phone, such as its theme choice.
    SharedPreferences.setMockInitialValues((jsonDecode(env['PREFS'] ?? '{}') as Map).cast<String, Object>());
    final size = (env['SIZE'] ?? '412x915').split('x').map(double.parse).toList();
    tester.view.physicalSize = Size(size[0], size[1]);
    tester.platformDispatcher.textScaleFactorTestValue = double.parse(env['TEXT'] ?? '1');
    tester.platformDispatcher.platformBrightnessTestValue = env['THEME'] == 'light' ? Brightness.light : Brightness.dark;
    tester.view.devicePixelRatio = 1;
    await tester.runAsync(() => loadFonts([
      for (final w in ['Regular', 'Medium', 'Bold']) 'test/fonts/Roboto-$w.ttf',
    ]));
    Future<void> settle(int frames) async {
      for (var i = 0; i < frames; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    try {
    await tester.runAsync(app.main);
    await settle(10);
    if (mode != Mode.signedOut) {
      await Supabase.instance.client.auth.recoverSession(jsonEncode(fakeSession));
      await settle(15);
    }
    final router = GoRouter.of(
      tester.element(find.byType(Navigator, skipOffstage: false).first),
    );
    if (only.isEmpty) {
      File('${env['OUT']}/paths.txt').writeAsStringSync(
        paths(router.configuration.routes).toSet().join('\n'),
      );
    } else {
      errors.clear();
      final params = net.world.saved['params'] as Map? ?? const {};
      final target = only.replaceAllMapped(RegExp(r':\w+'), (_) => '${params[only] ?? fakeId(2)}');
      // People reach a page through the first screen, which loads shared data
      // and may open a popup. Do the same, then go to the page.
      if (mode != Mode.signedOut && only != '/') {
        router.go('/');
        for (var i = 0; i < 8; i++) { // files and decoding need real time
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
          await settle(5);
        }
        for (var i = 0; i < 4; i++) {
          _popup(tester)?.pop();
          await settle(5);
        }
        errors.clear();
      }
      router.go(target);
      await settle(15);
      for (var i = 0; i < 3; i++) { // pictures decode in real time
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
        await settle(2);
      }
      if (tester.takeException() case final e?) errors.add('$e'.split('\n').first);
      final open = _open(router.routerDelegate.currentConfiguration.matches);
      final name = only == '/' ? 'root' : only.substring(1).replaceAll(RegExp(r'\W+'), '_');
      // A sheet or dialog that opened by itself is a page of its own: save it,
      // close it, then save what is underneath.
      final popups = <String>[];
      for (var top = _popup(tester); top != null && popups.length < 4; top = _popup(tester)) {
        final file = '${name}__popup${popups.length + 1}.png';
        await tester.runAsync(() => _capture(tester, '${out.path}/$file'));
        popups.add(file);
        top.pop();
        await settle(6);
      }
      final colors = await tester.runAsync(() => _capture(tester, '${out.path}/$name.png'));
      File('${out.path}/$name.json').writeAsStringSync(jsonEncode({
        'path': only,
        'landed': open.contains(target) ? target : open.lastOrNull,
        'target': target,
        'colors': colors,
        'popups': popups,
        'errorWidgets': find.byType(ErrorWidget).evaluate().length,
        'errors': errors.toSet().toList(),
        'texts': [
          for (final t in find.byType(RichText).evaluate())
            (t.widget as RichText).text.toPlainText(),
        ],
        'printed': printed,
        'requests': net.log,
        'channels': SpikeBinding.asked.toList(),
      }));
    }
    } catch (e, st) {
      stdout.writeln('PROBE FAILED $e\n$st\nEARLIER: ${errors.take(5)}\n${printed.take(20).join('\n')}');
      exit(1);
    }
    if (env['EXIT'] != null) exit(0); // saved; skip the test runner's teardown
    FlutterError.onError = original;
    debugPrint = originalPrint;
    tester.view.reset();
  });
}

// The navigator with a sheet, dialog or menu on top, if any.
NavigatorState? _popup(WidgetTester tester) {
  for (final e in find.byType(Navigator).evaluate()) {
    final nav = (e as StatefulElement).state as NavigatorState;
    Route<dynamic>? top;
    nav.popUntil((r) {
      top = r;
      return true;
    });
    if (top is PopupRoute) return nav;
  }
  return null;
}

// Every page on the stack, tabs included.
List<String> _open(List<RouteMatchBase> matches) => [
  for (final m in matches) ...[
    m.matchedLocation,
    if (m is ShellRouteMatch) ..._open(m.matches),
  ],
];

// Saves the whole screen; returns how many colours a coarse sample saw.
Future<int> _capture(WidgetTester tester, String file) async {
  final view = tester.binding.renderViews.first;
  final image = await (view.debugLayer! as OffsetLayer).toImage(Offset.zero & view.size, pixelRatio: 2);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  File(file).writeAsBytesSync(png!.buffer.asUint8List());
  final raw = (await image.toByteData())!;
  return {
    for (var y = 0; y < image.height; y += 23)
      for (var x = 0; x < image.width; x += 17) raw.getUint32((y * image.width + x) * 4),
  }.length;
}
