// Opens one page (ONLY) in one state (MODE) and saves its pictures and what
// went wrong under OUT/<state>. With TAP_SECONDS it then taps everything on the page
// and saves each sheet, dialog or unlisted page that opens. With no ONLY it
// just lists the routes. make.sh fills in the app's name below.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:APP_PACKAGE/APP_ENTRY' as app;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'harness.dart';
import 'schema.dart';
import 'phone.dart';
import 'world.dart';

final env = Platform.environment;

/// How long to keep tapping; none when not asked to.
final _tapSeconds = int.parse(env['TAP_SECONDS'] ?? '0');

/// Every size the open page is shown at, "412x915x1": width, height, text size.
final views = (env['VIEWS'] ?? '412x915x1').split(' ');

List<String> paths(List<RouteBase> routes, [String parent = '']) => [
  for (final r in routes) ...[
    if (r is GoRoute) _join(parent, r.path),
    ...paths(r.routes, r is GoRoute ? _join(parent, r.path) : parent),
  ],
];

/// Pages that sit inside the app's frame, such as its tabs.
Set<String> framed(List<RouteBase> routes, [String parent = '', bool inside = false]) => {
  for (final r in routes) ...{
    if (r is GoRoute && inside && r.parentNavigatorKey == null) _join(parent, r.path),
    ...framed(r.routes, r is GoRoute ? _join(parent, r.path) : parent,
        r is ShellRouteBase || inside && (r is! GoRoute || r.parentNavigatorKey == null)),
  },
};
String _join(String a, String b) {
  final plain = b.replaceAllMapped(RegExp(r'(:\w+)\([^)]*\)'), (m) => m[1]!); // ":id(\d+)" is ":id"
  return plain.startsWith('/') ? plain : '${a == '/' ? '' : a}/$plain';
}

void main() {
  GalleryBinding();
  final mode = Mode.values.byName(env['MODE'] ?? 'empty');
  final only = env['ONLY'] ?? '', name = env['NAME'] ?? '';
  final light = env['THEME'] == 'light';
  final out = Directory('${env['OUT']}/${mode.name}${light ? '_light' : ''}')..createSync(recursive: true);

  testWidgets('gallery', (tester) async {
    final errors = <String>[];
    FlutterError.onError = (d) {
      final at = '${d.stack}'.split('\n').where((l) => l.contains('package:${env['APP_NAME']}/')).firstOrNull;
      errors.add('${d.exceptionAsString().split('\n').first}${at == null ? '' : ' at ${at.trim()}'}');
    };
    final printed = <String>[];
    debugPrint = (m, {wrapWidth}) => printed.add('$m');

    // LATE: the app opens well, and its trouble starts on the way to the page.
    final late = env['LATE'] != null, role = env['ROLE'] ?? '';
    final net = FakeNet(late ? Mode.full : mode, World(Schema.load(env['MIGRATIONS']), env['FIXTURES'], role.isEmpty ? null : role));
    HttpOverrides.global = net;
    IOOverrides.global = NoSockets();
    // PREFS is what the app has stored on the phone, such as its theme choice.
    store({
      if (mode != Mode.signedOut)
        for (final key in (env['SESSIONS'] ?? '').split(' ')) key: jsonEncode(net.world.session),
      ...(jsonDecode(env['PREFS'] ?? '{}') as Map).cast<String, Object>(),
    }, online: () => net.mode != Mode.offline);
    void show(String view) {
      final [w, h, text] = view.split('x').map(double.parse).toList();
      tester.view.physicalSize = Size(w, h);
      tester.platformDispatcher.textScaleFactorTestValue = text;
    }
    show(views.first);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.platformBrightnessTestValue = light ? Brightness.light : Brightness.dark;
    await tester.runAsync(() => loadFonts([
      for (final w in ['Regular', 'Medium', 'Bold']) '${env['FONTS']}/Roboto-$w.ttf',
    ]));
    Future<void> settle(int frames) async {
      for (var i = 0; i < frames; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }
    // Files and pictures load in real time, not in the test's own.
    Future<void> load(int times, int frames) async {
      for (var i = 0; i < times; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
        await settle(frames);
      }
    }
    // The picture of what is on screen now, at every size.
    Future<List<Map<String, Object?>>> shoot(String file) async {
      final shots = <Map<String, Object?>>[];
      for (final view in views) {
        if (view != views.first) {
          errors.clear();
          show(view);
          await settle(4);
        }
        for (final p in tester.allRenderObjects.whereType<RenderParagraph>()) {
          if (_foreign.hasMatch(p.text.toPlainText())) p.text = _readable(p.text);
        }
        await tester.pump();
        final png = '$file@$view.png';
        final (colors, bright) = (await tester.runAsync(() => _capture(tester, '${out.path}/$png')))!;
        shots.add({
          'view': view, 'file': png, 'colors': colors, 'bright': bright,
          'errorWidgets': find.byType(ErrorWidget).evaluate().length,
          'errors': errors.toSet().toList(),
        });
      }
      if (views.length > 1) {
        show(views.first);
        await settle(4);
        errors.clear();
      }
      return shots;
    }

    try {
      await tester.runAsync(app.main);
      await settle(10);
      if (mode != Mode.signedOut) {
        await signIn(jsonEncode(net.world.session));
        await settle(15);
      }
      // Asked for each time: signing out can make the app build a new one.
      GoRouter? last;
      GoRouter router() {
        final nav = find.byType(Navigator, skipOffstage: false).evaluate().firstOrNull;
        return last = nav == null ? last! : GoRouter.of(nav);
      }
      final all = paths(router().configuration.routes).toSet();
      if (only.isEmpty) {
        File('${env['OUT']}/paths.txt').writeAsStringSync(all.join('\n'));
        exit(0);
      }
      final target = net.world.address(only), path = Uri.parse(target).path;
      List<String> open() => _open(router().routerDelegate.currentConfiguration.matches);
      var home = '';
      // A tab is switched to. Any other page opens on top of the first one, as
      // it does for people, so it can close itself or go back.
      final onTop = mode != Mode.signedOut && !framed(router().configuration.routes).contains(only);
      Future<void> visit() async {
        if (onTop && home.isNotEmpty && home != path) {
          if (open().length != 1 || open().first != home) router().go(home);
          await settle(3);
          unawaited(router().push(target));
        } else {
          router().go(target);
        }
        await settle(15);
        await load(3, 2);
      }
      // People reach a page through the first screen, which loads shared data
      // and may open a popup. Do the same, then go to the page.
      if (mode != Mode.signedOut && only != '/') {
        if (all.contains('/')) router().go('/');
        await load(8, 5);
        for (var i = 0; i < 4; i++) {
          _popup(tester)?.$1.pop();
          await settle(5);
        }
      }
      errors.clear();
      home = open().lastOrNull ?? '';
      if (late) {
        net.mode = mode;
        networkChanged();
      }
      await visit();
      if (tester.takeException() case final e?) errors.add('$e'.split('\n').first);
      final at = open();
      // A sheet or dialog that opened by itself is a page of its own: save it,
      // close it, then save what is underneath.
      final popups = <Map<String, Object?>>[];
      for (var top = _popup(tester); top?.$2 is PopupRoute && popups.length < 4; top = _popup(tester)) {
        popups.add({
          'id': 'auto${popups.length + 1}', ..._about(tester, top!.$2),
          'shots': await shoot('${name}__auto${popups.length + 1}'),
        });
        top.$1.pop();
        await settle(6);
      }
      // A page that was left half tapped: keep what it has and go on from there.
      final before = File('${out.path}/$name.json');
      final Map<String, Object?> result = before.existsSync() ? jsonDecode(before.readAsStringSync()) as Map<String, Object?> : {
        'path': only,
        'landed': at.contains(path) ? path : at.lastOrNull,
        'target': path,
        'home': home,
        'reached': at.contains(path),
        'popups': popups,
        'shots': await shoot(name),
        'texts': _texts(find.byType(RichText)),
        'printed': printed,
        'requests': net.log,
        'channels': GalleryBinding.asked.toList(),
      };
      // In one step, so a page that is stopped half way leaves a whole file.
      void save() => (File('${before.path}.new')..writeAsStringSync(jsonEncode(result))).renameSync(before.path);
      if (!before.existsSync()) save();

      if (_tapSeconds > 0 && at.contains(path)) {
        final left = Stopwatch()..start();
        Set<String> kept(String key) => {...?(result[key] as List?)?.cast<String>()};
        final spent = result['seconds'] as int? ?? 0;
        final leads = kept('leads'), tapped = kept('tapped'), kinds = kept('kinds'), perPlace = <String, int>{};
        final found = result['popups'] as List;
        Brightness theme() => Theme.of(find.byType(Navigator, skipOffstage: false).evaluate().first).brightness;
        final started = theme();
        void note({required bool done}) {
          result.addAll({
            'leads': leads.toList(), 'tapped': tapped.toList(), 'kinds': kinds.toList(),
            'seconds': spent + left.elapsed.inSeconds, 'done': done,
          });
          save();
        }

        // Taps everything on the page, or in the sheet that is open on top,
        // and goes on inside whatever opens. [reopen] brings the sheet back
        // when a tap closed it.
        // ponytail: fixed limits; the time one is what a very busy page hits.
        Future<void> explore(Route<dynamic>? on, int depth, Future<Route<dynamic>?> Function() reopen) async {
          while (tapped.length < 150 && spent + left.elapsed.inSeconds < _tapSeconds) {
            final todo = _spots(tester, on).where((s) => !tapped.contains(s.key) && (perPlace[s.place] ?? 0) < 8).toList();
            // Signing out ends the visit, so it goes last.
            final spot = todo.where((s) => !_leaves.hasMatch(s.label)).firstOrNull ?? todo.firstOrNull;
            if (spot == null) break;
            tapped.add(spot.key);
            note(done: false);
            perPlace.update(spot.place, (n) => n + 1, ifAbsent: () => 1);
            errors.clear();
            Future<Route<dynamic>?> press(_Spot s) async {
              await s.bringUp();
              await settle(2);
              final where = s.center();
              if (where == null) return on;
              await (s.long ? tester.longPressAt(where) : tester.tapAt(where));
              await settle(7);
              await load(1, 2);
              return _popup(tester)?.$2;
            }
            try {
              final top = await press(spot);
              if (top != null && top != on) {
                final about = _about(tester, top);
                // The same sheet about someone else is the same sheet: go by the
                // lines of code it came from, and leave that list of rows alone.
                final kind = '${about['name']} ${(about['places'] as List).take(8)}';
                if (kinds.add(kind)) {
                  final id = _hash(spot.key);
                  found.add({'id': id, 'tap': spot.label, ...about, 'shots': await shoot('${name}__$id')});
                  save();
                  if (depth < 3) {
                    await explore(top, depth + 1, () async {
                      final again = _spots(tester, on).where((s) => s.key == spot.key).firstOrNull;
                      return again == null ? null : await press(again);
                    });
                  }
                } else {
                  perPlace[spot.place] = perPlace[spot.place]! + 4;
                }
              }
            } catch (e) {
              printed.add('tap ${spot.label}: $e');
            }
            tester.takeException();
            // That button changed the app's theme, which would show in every
            // later picture. make.sh opens the app afresh to go on.
            if (theme() != started) exit(0);
            // Back to where this tap was made.
            for (var top = _popup(tester), n = 0; top != null && top.$2 != on && n < 5; top = _popup(tester), n++) {
              top.$1.pop();
              await settle(5);
            }
            leads.addAll(open()); // pages this one links to
            if (!open().contains(path) || open().length != at.length) {
              await visit();
              if (!open().contains(path)) break; // signed out, or the page is gone
            }
            if (on != null && _popup(tester)?.$2 != on) {
              on = await reopen();
              if (on == null) break;
            }
          }
        }
        // The page may have opened another by hand, such as the camera.
        await explore(_popup(tester)?.$2, 1, () async {
          await visit();
          return _popup(tester)?.$2;
        });
        note(done: true);
      }
    } catch (e, st) {
      stdout.writeln('FAILED $e\n$st\nEARLIER: ${errors.take(5)}\n${printed.take(20).join('\n')}');
      exit(1);
    }
    exit(0); // saved; skip the test runner's teardown
  });
}

// What is open above the page, if anything: a sheet, dialog or menu, or a page
// the app opens by hand and not through its router.
(NavigatorState, Route<dynamic>)? _popup(WidgetTester tester) {
  for (final e in find.byType(Navigator).evaluate()) {
    final nav = (e as StatefulElement).state as NavigatorState;
    Route<dynamic>? top;
    nav.popUntil((r) {
      top = r;
      return true;
    });
    if (top case final r? when r is PopupRoute || (r.settings is! Page && !r.isFirst)) return (nav, r);
  }
  return null;
}

// A phone finds a font for emoji and other scripts by itself; the test engine
// has to be told their names.
final _foreign = RegExp('[^\\u0000-\\u024f\\ue000-\\uf8ff]');
const _fonts = [
  'Noto Color Emoji', 'Noto Sans Devanagari', 'Noto Sans Arabic', 'Noto Sans Hebrew', 'Noto Sans Bengali',
  'Noto Sans Gujarati', 'Noto Sans Gurmukhi', 'Noto Sans Tamil', 'Noto Sans Telugu', 'Noto Sans Kannada',
  'Noto Sans Malayalam', 'Noto Sans Thai', 'Noto Sans CJK SC', 'Noto Sans CJK JP', 'Noto Sans', 'Noto Sans Symbols2',
];
InlineSpan _readable(InlineSpan s) => s is! TextSpan ? s : TextSpan(
  text: s.text,
  children: s.children?.map(_readable).toList(),
  style: (s.style ?? const TextStyle()).copyWith(fontFamilyFallback: [...?s.style?.fontFamilyFallback, ..._fonts]),
  recognizer: s.recognizer, semanticsLabel: s.semanticsLabel, locale: s.locale,
);

List<String> _texts(Finder f) => [for (final t in f.evaluate()) (t.widget as RichText).text.toPlainText()];

// ── Where a widget was written, from Flutter's own inspector ──────────────
final _service = WidgetInspectorService.instance;
final _home = 'file://${Directory.current.path}/lib/';

/// "lib/pages/home.dart:12" for a widget the app itself creates, else null.
String? _place(Element e) {
  if (!debugIsWidgetLocalCreation(e.widget)) return null;
  final at = e.toDiagnosticsNode().toJsonMap(InspectorSerializationDelegate(service: _service))['creationLocation'] as Map?;
  final file = '${at?['file']}';
  return file.startsWith(_home) ? 'lib/${file.substring(_home.length)}:${at!['line']}' : null;
}

String _hash(String s) {
  var h = 0x811c9dc5;
  for (final c in utf8.encode(s)) {
    h = (h ^ c) * 0x01000193 & 0xffffffff;
  }
  return h.toRadixString(16).padLeft(8, '0');
}

/// The app's own widget classes, to name a popup after its widget.
final _classes = {
  for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
    if (f.path.endsWith('.dart'))
      for (final m in RegExp(r'^class (\w+) extends (?:\w*Widget)\b', multiLine: true).allMatches(f.readAsStringSync())) m.group(1)!,
};

final _kinds = RegExp(r'(Sheet|Dialog|Screen|Page|Viewer|View|Menu|Picker|Popup|Card|Drawer|Panel|Form)$');

/// A popup's name, its text, and the lines of code it came from.
Map<String, Object?> _about(WidgetTester tester, Route<dynamic> route) {
  final places = <String>{}, texts = <String>[];
  String? name;
  for (final scope in find.byWidgetPredicate((w) => w.runtimeType.toString().startsWith('_ModalScope<')).evaluate()) {
    if (!identical((scope.widget as dynamic).route, route)) continue;
    void look(Element e) {
      if (places.length < 40) {
        if (_place(e) case final p?) places.add(p);
      }
      final type = '${e.widget.runtimeType}'.split('<').first;
      if (_classes.contains(type) && _kinds.hasMatch(type)) name ??= type;
      if (e.widget case final RichText t) texts.add(t.text.toPlainText());
      e.visitChildren(look);
    }
    look(scope);
  }
  return {'name': name, 'places': places.toList(), 'texts': texts, 'page': route is! PopupRoute};
}

final _leaves = RegExp(r'\b(sign|log) ?(out|off)\b|delete (my )?account', caseSensitive: false);

/// Something on the page that answers a tap.
class _Spot {
  _Spot(this.element, this.place, this.label, this.long);
  final Element element;
  final String place, label;
  final bool long; // pressed and held
  String get key => '$place|$label${long ? '|held' : ''}';

  Future<void> bringUp() => Scrollable.ensureVisible(element, alignment: 0.5);
  Offset? center() {
    final box = element.renderObject;
    if (!element.mounted || box is! RenderBox || !box.attached || !box.hasSize || box.size.isEmpty) return null;
    final at = box.localToGlobal(box.size.center(Offset.zero));
    final view = element.findRenderObject()!.owner == null ? Size.zero : MediaQuery.sizeOf(element);
    return (Offset.zero & view).contains(at) ? at : null;
  }
}

/// What can be tapped in [on], the sheet on top, or on the page when nothing is.
Iterable<_Spot> _spots(WidgetTester tester, Route<dynamic>? on) sync* {
  final found = <String>{};
  (bool, bool) answers(Widget w) => switch (w) {
    InkResponse(:final onTap, :final onLongPress) => (onTap != null, onLongPress != null),
    GestureDetector(:final onTap, :final onLongPress) => (onTap != null, onLongPress != null),
    _ => (false, false),
  };
  final tappable = find.byWidgetPredicate((w) => answers(w) != (false, false));
  for (final e in tappable.evaluate()) {
    if (on != null && ModalRoute.of(e) != on) continue;
    // The chain of the app's own lines above it: rows of one list share it.
    final chain = <String>{?_place(e)};
    final texts = <String>[];
    e.visitAncestorElements((a) {
      if (_place(a) case final p?) chain.add(p);
      return chain.length < 12;
    });
    void read(Element c) {
      if (c.widget case final RichText t) texts.add(t.text.toPlainText());
      if (c.widget case final Icon i) texts.add('icon ${i.semanticLabel ?? i.icon?.codePoint.toRadixString(16)}');
      c.visitChildren(read);
    }
    read(e);
    if (chain.isEmpty) continue;
    final place = chain.join('<');
    final label = texts.join(' ');
    // An InkWell and the GestureDetector inside it are one button.
    var (tap, hold) = answers(e.widget);
    e.visitAncestorElements((a) {
      final (t, h) = a.widget is InkResponse ? answers(a.widget) : (false, false);
      tap = tap && !t;
      hold = hold && !h;
      return (tap || hold) && a.widget is! Scrollable;
    });
    if (tap && found.add('$place|$label')) yield _Spot(e, place, label, false);
    if (hold && found.add('$place|$label|held')) yield _Spot(e, place, label, true);
  }
}

// Every page on the stack, tabs included.
List<String> _open(List<RouteMatchBase> matches) => [
  for (final m in matches) ...[
    m.matchedLocation,
    if (m is ShellRouteMatch) ..._open(m.matches),
  ],
];

// Saves the whole screen; returns how many colours a coarse sample saw and
// how bright they are, from 0 to 1.
Future<(int, double)> _capture(WidgetTester tester, String file) async {
  final view = tester.binding.renderViews.first;
  final image = await (view.debugLayer! as OffsetLayer).toImage(Offset.zero & view.size, pixelRatio: 2);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  File(file).writeAsBytesSync(png!.buffer.asUint8List());
  final raw = (await image.toByteData())!;
  final seen = [
    for (var y = 0; y < image.height; y += 23)
      for (var x = 0; x < image.width; x += 17) raw.getUint32((y * image.width + x) * 4),
  ];
  image.dispose();
  final light = seen.fold(0, (n, c) => n + (c >> 24 & 255) + (c >> 16 & 255) + (c >> 8 & 255));
  return (seen.toSet().length, light / seen.length / 765);
}
