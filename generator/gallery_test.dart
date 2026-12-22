// Opens one page (ONLY) in one state (MODE) and saves its pictures and what
// went wrong under OUT/<state>. With TAP_SECONDS it then taps everything on the page
// and saves each sheet, dialog or unlisted page that opens. With no ONLY it
// just lists the routes. make.sh fills in the app's name below.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:APP_PACKAGE/APP_ENTRY' as app;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'harness.dart';
import 'openers.dart';
import 'sample.dart';
import 'schema.dart';
import 'phone.dart';
import 'world.dart';

part 'interactions.dart';

final env = Platform.environment;

/// How long to keep tapping; none when not asked to.
final _tapSeconds = int.parse(env['TAP_SECONDS'] ?? '0');

/// Every size the open page is shown at, "412x915x1": width, height, text size.
final views = (env['VIEWS'] ?? '412x915x1').split(' ');

List<String> paths(List<RouteBase> routes, [String parent = '']) => [
  for (final r in routes) ...[if (r is GoRoute) _join(parent, r.path), ...paths(r.routes, r is GoRoute ? _join(parent, r.path) : parent)],
];

/// Pages that sit inside the app's frame, such as its tabs.
Set<String> framed(List<RouteBase> routes, [String parent = '', bool inside = false]) => {
  for (final r in routes) ...{
    if (r is GoRoute && inside && r.parentNavigatorKey == null) _join(parent, r.path),
    ...framed(
      r.routes,
      r is GoRoute ? _join(parent, r.path) : parent,
      r is ShellRouteBase || inside && (r is! GoRoute || r.parentNavigatorKey == null),
    ),
  },
};
String _join(String a, String b) {
  final plain = b.replaceAllMapped(RegExp(r'(:\w+)\([^)]*\)'), (m) => m[1]!); // ":id(\d+)" is ":id"
  return plain.startsWith('/') ? plain : '${a == '/' ? '' : a}/$plain';
}

void main() {
  GalleryBinding();
  WidgetsApp.debugAllowBannerOverride = false; // the app as people see it, without the DEBUG ribbon
  // Which line of the app opened a sheet or dialog, even one drawn by Flutter.
  FlutterMemoryAllocations.instance.addListener((e) {
    if (e is! ObjectCreated) return;
    final layer = e.object is ValueNotifier && '${e.object.runtimeType}'.contains('_OverlayEntryWidgetState');
    if (e.object is! PopupRoute && !layer) return;
    final stack = '${StackTrace.current}';
    final lines = RegExp('package:${env['APP_NAME']}/(\\S+?\\.dart):(\\d+)').allMatches(stack);
    if (lines.isEmpty) return;
    // A layer the app put on screen itself, such as a toast, and not one of a
    // page or popup: the lines that called for it.
    if (layer) {
      if (!RegExp(r'package:flutter/src/(?!foundation/|widgets/overlay\.dart)').hasMatch(stack.substring(0, lines.first.start))) {
        _toastFrom.addAll(lines.take(4).map((m) => 'lib/${m[1]}:${m[2]}'));
      }
      return;
    }
    _openers[e.object] = 'lib/${lines.first[1]}:${lines.first[2]}';
    _callers[e.object] = lines.take(3).map((m) => 'lib/${m[1]}:${m[2]}').toList();
    opened.add(_openers[e.object]!);
  });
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
    final schema = Schema.prepared("${env['OUT']}/schema.json", env['MIGRATIONS']);
    final net = FakeNet(late ? Mode.full : mode, World.capture(schema, env['FIXTURES'], role.isEmpty ? null : role));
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
    await tester.runAsync(
      () => loadFonts([
        for (final w in ['Regular', 'Medium', 'Bold']) '${env['FONTS']}/Roboto-$w.ttf',
      ]),
    );
    Future<void> settle(int frames) async {
      for (var i = 0; i < frames; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    // Files and pictures load in real time, not in the test's own.
    final wait = int.parse(env['ASSET_WAIT_MS'] ?? '60');
    Future<void> load(int times, int frames) async {
      for (var i = 0; i < times; i++) {
        final pending = PaintingBinding.instance.imageCache.pendingImageCount > 0;
        final delay = Duration(milliseconds: pending && wait < 60 ? 60 : wait);
        await tester.runAsync(() => Future<void>.delayed(delay));
        await settle(frames);
      }
    }

    // The picture of what is on screen now, at every size.
    Future<List<Map<String, Object?>>> shoot(String file) async {
      seen.addAll(_shown(tester));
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
          'view': view,
          'file': png,
          'colors': colors,
          'bright': bright,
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
      await tester.runAsync(() async => app.main());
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
      // A popup or screen that tapping did not reach, see openers.py.
      final opener = openers[only];
      sample.world = net.world;
      var target = net.world.address(opener == null ? only : opener.route ?? '/'), path = Uri.parse(target).path;
      List<String> open() => _open(router().routerDelegate.currentConfiguration.matches);
      var home = '';
      // A tab is switched to. Any other page opens on top of the first one, as
      // it does for people, so it can close itself or go back.
      final onTop = mode != Mode.signedOut && !framed(router().configuration.routes).contains(opener?.route ?? only);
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
      if (opener != null && opener.route == null) target = path = home;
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
        popups.add({'id': 'auto${popups.length + 1}', ..._about(tester, top!.$2), 'shots': await shoot('${name}__auto${popups.length + 1}')});
        top.$1.pop();
        await settle(6);
      }
      // A page that was left half tapped: keep what it has and go on from there.
      final before = File('${out.path}/$name.json');
      final Map<String, Object?> result = before.existsSync()
          ? jsonDecode(before.readAsStringSync()) as Map<String, Object?>
          : {
              'schemaVersion': 1,
              'path': only,
              'landed': at.contains(path) ? path : at.lastOrNull,
              'target': path,
              'home': home,
              'reached': at.contains(path),
              'popups': popups,
              'opened': opened.toList(),
              'base': _shown(tester).toList(),
              'shots': opener == null ? await shoot(name) : const [],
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
        final leads = kept('leads'), tapped = kept('tapped'), kinds = kept('kinds'), perPlace = <String, int>{}, opens = <String>{};
        final found = result['popups'] as List;
        opened.addAll(kept('opened'));
        Brightness theme() => Theme.of(find.byType(Navigator, skipOffstage: false).evaluate().first).brightness;
        final started = theme();
        void note({required bool done}) {
          result.addAll({
            'opened': opened.toList(),
            'seen': seen.toList(),
            'leads': leads.toList(),
            'tapped': tapped.toList(),
            'kinds': kinds.toList(),
            'seconds': spent + left.elapsed.inSeconds,
            'done': done,
          });
          save();
        }

        // Taps everything on the page, or in the sheet that is open on top,
        // and goes on inside whatever opens. [reopen] brings the sheet back
        // when a tap closed it.
        // ponytail: fixed limits; the time one is what a very busy page hits.
        Future<void> explore(Route<dynamic>? on, int depth, Future<Route<dynamic>?> Function() reopen) async {
          // First as it is, then with every field filled in, which is what wakes
          // up a form's buttons, and last the back button, which may ask first.
          var step = 0;
          final lists = _ListVisit();
          final extended = mode == Mode.full && !light;
          if (extended) lists.remember(on);
          // Buttons that swapped what is on screen, such as tabs and "Show
          // more", with how often each was used again to bring things back.
          final swaps = <String, int>{};
          // Buttons seen here but not tapped yet: another tap may switch one off.
          final waiting = <String>{};
          var afresh = false;
          final layer = on == null ? path : '${_about(tester, on)['name']} ${_openers[on]}';
          while (tapped.length < 400 && spent + left.elapsed.inSeconds < _tapSeconds) {
            String key(_Spot s) => step == 0 ? s.key : '${s.key}|filled';
            String place(_Spot s) => step == 0 ? s.place : '${s.place}|filled';
            final now = step > 1 ? <_Spot>[] : _spots(tester, on).toList();
            final todo = now
                .where((s) => !tapped.contains(key(s)) && (perPlace[place(s)] ?? 0) < (step == 0 ? 8 : 2) && (step == 0 || !opens.contains(s.key)))
                .toList();
            if (step == 0) waiting.addAll(todo.map((s) => s.key));
            // A choice can enable a submit button only after form entry.
            // Try newly enabled controls before toggling that choice back.
            final safe = todo.where((s) => !_leaves.hasMatch(s.label));
            var spot =
                (extended && step == 0 ? safe.where(_choice).firstOrNull : null) ??
                (step == 1 ? safe.where((s) => !tapped.contains(s.key) && !s.long && !_choice(s)).firstOrNull : null) ??
                safe.firstOrNull ??
                todo.firstOrNull;
            if (spot == null) {
              if (extended && step == 0 && lists.advance()) {
                await settle(3);
                continue;
              }
              final swap = now.where((s) => (swaps[s.key] ?? 9) < 2).firstOrNull;
              if (swap != null) {
                swaps[swap.key] = swaps[swap.key]! + 1;
                await swap.bringUp();
                if (swap.center() case final at?) await tester.tapAt(at);
                await settle(7);
                await load(1, 2);
                for (var t = _popup(tester), n = 0; t != null && t.$2 != on && n < 5; t = _popup(tester), n++) {
                  t.$1.pop();
                  await settle(5);
                }
                if (open().contains(path) && open().length == at.length && (on == null || _popup(tester)?.$2 == on)) continue;
                await visit();
                if (on != null) on = await reopen();
                if (on == null && depth > 1) break;
                continue;
              }
              if (step == 0 && on != null && !afresh && waiting.any((k) => !tapped.contains(k))) {
                afresh = true;
                await visit();
                on = await reopen();
                if (on == null) break;
                continue;
              }
              if (step++ == 0) {
                if (_fields(tester, on).isNotEmpty) {
                  await _fill(tester, on);
                  await settle(6);
                  await load(1, 2);
                } else {
                  step = 2;
                }
              }
              if (step != 2) {
                if (step > 2) break;
                continue;
              }
              spot = _Spot.back('$layer|back');
              if (tapped.contains(spot.key)) break;
            }
            tapped.add(key(spot));
            note(done: false);
            perPlace.update(place(spot), (n) => n + 1, ifAbsent: () => 1);
            errors.clear();
            Future<Route<dynamic>?> press(_Spot s) async {
              _toastFrom.clear();
              if (step > 0) await _fill(tester, on);
              if (s.element == null) {
                await tester.binding.handlePopRoute();
                await settle(7);
                final top = _popup(tester)?.$2;
                return top is PopupRoute ? top : on;
              }
              // Entering a query can remove the selected row or replace its
              // element. Never use a detached context for ensureVisible.
              if (!s.element!.mounted) {
                final current = _spots(tester, on).where((candidate) => candidate.key == s.key).firstOrNull;
                if (current == null) return on;
                s = current;
              }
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
              final already = _notice(tester);
              final top = await press(spot);
              // A SnackBar, banner or toast: pictured before it goes, then
              // taken away so it is in no later picture.
              if (_notice(tester) case final n? when n != already) {
                final about = _about(tester, null, inside: n);
                final places = about['places'] = [..._toastFrom, ...about['places'] as List<String>];
                if (kinds.add('notice ${places.take(8)}')) {
                  final id = 'n${_hash(spot.key)}';
                  found.add({'id': id, 'tap': spot.label, ...about, 'page': false, 'notice': true, 'shots': await shoot('${name}__$id')});
                  save();
                }
                await _quiet(tester);
              }
              if (top != null && top != on) {
                opens.add(spot.key);
                final about = _about(tester, top);
                // The same sheet about someone else is the same sheet: go by the
                // lines of code it came from, and leave that list of rows alone.
                final places = about['places'] as List<String>, from = places.firstOrNull?.split(':').first;
                final kind = '${about['name']} ${places.take(8)} ${places.where((p) => p.split(':').first != from).take(3)}';
                if (kinds.add(kind)) {
                  final id = _hash(spot.key);
                  found.add({'id': id, 'tap': spot.label, ...about, 'shots': await shoot('${name}__$id')});
                  save();
                  if (depth < 5) {
                    await explore(top, depth + 1, () async {
                      // A tap that left the page took this sheet's parent along.
                      for (var t = _popup(tester), n = 0; t != null && t.$2 != on && n < 5; t = _popup(tester), n++) {
                        t.$1.pop();
                        await settle(5);
                      }
                      if (on != null && _popup(tester)?.$2 != on) on = await reopen();
                      if (on == null && depth > 1) return null;
                      if (step == 1) {
                        await _fill(tester, on);
                        await settle(3);
                      }
                      final again = spot!.element == null ? spot : _spots(tester, on).where((s) => s.key == spot!.key).firstOrNull;
                      return again == null ? null : await press(again);
                    });
                  }
                } else {
                  perPlace[place(spot)] = perPlace[place(spot)]! + 4;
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
            if (step < 2 &&
                spot.element != null &&
                !opens.contains(spot.key) &&
                open().contains(path) &&
                open().length == at.length &&
                _popup(tester)?.$2 == on) {
              final after = {for (final s in _spots(tester, on)) s.key};
              if (now.any((s) => s.key != spot!.key && !after.contains(s.key))) swaps[spot.key] = 0;
            }
            if (!open().contains(path) || open().length != at.length) {
              await visit();
              if (!open().contains(path)) break; // signed out, or the page is gone
            }
            if (on != null && _popup(tester)?.$2 != on) {
              on = await reopen();
              if (on == null) break;
            }
          }
          lists.restore();
        }

        if (opener != null) {
          // Only this isolated supplemental visit may simulate a successful
          // row-returning mutation. Explicit fixture replies still win.
          final schema = net.world.schema;
          for (final entry in schema.functions.entries) {
            if (entry.value.$1 == 'scalar' && schema.tables.containsKey(entry.value.$2)) {
              schema.reads.add(entry.key);
            }
          }
          Object? owner(bool Function(Object) isIt) {
            for (final e in tester.allElements) {
              if (e is StatefulElement && isIt(e.state)) return e.state;
              if (isIt(e.widget)) return e.widget;
            }
            return null;
          }

          Future<Route<dynamic>?> direct() async {
            await visit();
            final inside = find.byType(Scaffold).evaluate().lastOrNull ?? find.byType(Navigator).evaluate().last;
            final needs = opener.isIt;
            if (opener.show case final show? when opener.route == null || needs != null && owner(needs) == null) {
              final nav = Navigator.of(inside, rootNavigator: true);
              if (RegExp(r'(Screen|Page|Viewer)$').hasMatch(opener.widget)) {
                unawaited(
                  nav.push(
                    MaterialPageRoute<void>(
                      builder: (c) => Material(type: MaterialType.transparency, child: show(c)),
                    ),
                  ),
                );
              } else if (opener.widget.endsWith('Sheet')) {
                unawaited(showModalBottomSheet<void>(context: inside, useRootNavigator: true, isScrollControlled: true, builder: show));
              } else if (opener.widget.endsWith('Dialog')) {
                unawaited(showDialog<void>(context: inside, builder: show));
              } else {
                unawaited(
                  nav.push(
                    MaterialPageRoute<void>(
                      builder: (c) => Scaffold(body: SafeArea(child: show(c))),
                    ),
                  ),
                );
              }
              await settle(12);
              await load(3, 2);
            }
            if (opener.call case final call?) {
              final state = needs == null ? null : owner(needs);
              if (needs != null && state == null) throw 'what it belongs to is not on screen';
              final under = _popup(tester)?.$2;
              _toastFrom.clear();
              call(state, state is State ? state.context : inside);
              await settle(8);
              await load(2, 2);
              if (_notice(tester) case final n?) {
                final about = _about(tester, null, inside: n);
                about['places'] = [..._toastFrom, ...about['places'] as List<String>];
                if (kinds.add('direct notice ${about['places']}')) {
                  found.add({
                    'id': 'notice',
                    ...about,
                    'page': false,
                    'notice': true,
                    if (opener.syntheticEvent) 'syntheticEvent': true,
                    'shots': await shoot('${name}__notice'),
                  });
                  save();
                }
                await _quiet(tester);
                if (_popup(tester)?.$2 == under) return null;
              }
              if (_popup(tester)?.$2 == under) throw 'its code ran and opened nothing';
            }
            return _popup(tester)?.$2;
          }

          try {
            final top = await direct();
            if (top != null && kinds.add(only)) {
              found.add({'id': 'direct', 'tap': '', ..._about(tester, top), 'shots': await shoot('${name}__direct')});
              save();
            }
            if (top != null) await explore(top, 1, direct);
          } catch (e) {
            printed.add('opening $only: $e');
          }
          note(done: true);
          exit(0);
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
  'Noto Color Emoji',
  'Noto Sans Devanagari',
  'Noto Sans Arabic',
  'Noto Sans Hebrew',
  'Noto Sans Bengali',
  'Noto Sans Gujarati',
  'Noto Sans Gurmukhi',
  'Noto Sans Tamil',
  'Noto Sans Telugu',
  'Noto Sans Kannada',
  'Noto Sans Malayalam',
  'Noto Sans Thai',
  'Noto Sans CJK SC',
  'Noto Sans CJK JP',
  'Noto Sans',
  'Noto Sans Symbols2',
];
InlineSpan _readable(InlineSpan s) => s is! TextSpan
    ? s
    : TextSpan(
        text: s.text,
        children: s.children?.map(_readable).toList(),
        style: (s.style ?? const TextStyle()).copyWith(fontFamilyFallback: [...?s.style?.fontFamilyFallback, ..._fonts]),
        recognizer: s.recognizer,
        semanticsLabel: s.semanticsLabel,
        locale: s.locale,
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

/// A popup's name, its text, and the lines of code it came from; or those of
/// a notification, shown [inside] that element.
Map<String, Object?> _about(WidgetTester tester, Route<dynamic>? route, {Element? inside}) {
  final places = <String>{}, texts = <String>[];
  String? name;
  void look(Element e) {
    if (places.length < 40) {
      if (_place(e) case final p?) places.add(p);
    }
    final type = '${e.widget.runtimeType}'.split('<').first;
    if (_classes.contains(type) && _kinds.hasMatch(type)) name ??= type;
    if (e.widget case final RichText t) texts.add(t.text.toPlainText());
    e.visitChildren(look);
  }

  if (inside != null) look(inside);
  for (final scope in find.byWidgetPredicate((w) => w.runtimeType.toString().startsWith('_ModalScope<')).evaluate()) {
    if (route != null && identical((scope.widget as dynamic).route, route)) look(scope);
  }
  return {
    'name': name,
    'places': {if (route != null) ?_openers[route], ...places}.toList(),
    if (route != null) 'callers': _callers[route] ?? <String>[],
    'texts': texts,
    'page': route is! PopupRoute,
  };
}

/// The lines that called for each layer the app put on screen since the last tap.
final _toastFrom = <String>{};

/// A SnackBar or MaterialBanner shown by the app, or its own toast, if one is on screen.
Element? _notice(WidgetTester tester) {
  bool own(Element e) {
    var mine = false, page = false;
    void look(Element c) {
      if ('${c.widget.runtimeType}'.startsWith('_ModalScope<')) page = true;
      if (_place(c) != null) mine = true;
      if (!page) c.visitChildren(look);
    }

    look(e);
    return mine && !page;
  }

  return find
      .byWidgetPredicate(
        (w) => switch (w) {
          SnackBar(:final animation) || MaterialBanner(:final animation) => animation != null, // inline ones have none
          _ => _toastFrom.isNotEmpty && '${w.runtimeType}' == '_OverlayEntryWidget',
        },
      )
      .evaluate()
      .where((e) => e.widget is SnackBar || e.widget is MaterialBanner || own(e))
      .firstOrNull;
}

/// Takes notifications away: SnackBars and banners at once, toasts in their own time.
Future<void> _quiet(WidgetTester tester) async {
  for (final e in find.byType(ScaffoldMessenger).evaluate()) {
    ((e as StatefulElement).state as ScaffoldMessengerState)
      ..clearSnackBars()
      ..clearMaterialBanners();
  }
  for (var i = 0; i < 10 && _notice(tester) != null; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
  _toastFrom.clear();
}

/// The line of the app each sheet or dialog was opened from, and all of them.
final _openers = Expando<String>();
final _callers = Expando<List<String>>();
final opened = <String>{};

/// The app's own widgets that were on screen in any picture.
final seen = <String>{};
Set<String> _shown(WidgetTester tester) => {
  for (final e in tester.allElements)
    if ('${e.widget.runtimeType}'.split('<').first case final t when _classes.contains(t)) t,
};

/// The fields in [on], or on the page, that can be typed in.
List<Element> _fields(WidgetTester tester, Route<dynamic>? on) => [
  for (final e in find.byWidgetPredicate((w) => w is EditableText && !w.readOnly).evaluate())
    if (on == null || ModalRoute.of(e) == on) e,
];

/// Types something fitting in every field that is still empty.
Future<void> _fill(WidgetTester tester, Route<dynamic>? on) async {
  for (final e in _fields(tester, on).take(8)) {
    if (!e.mounted) continue;
    final field = e.widget as EditableText;
    if (field.controller.text.isNotEmpty) continue;
    final hint = e.findAncestorWidgetOfExactType<TextField>()?.decoration;
    final about = '${hint?.labelText} ${hint?.hintText}'.toLowerCase(), type = field.keyboardType;
    final text = type == TextInputType.emailAddress || about.contains('email')
        ? 'asha@example.com'
        : type == TextInputType.phone
        ? '9876500000'
        : type.index == TextInputType.number.index
        ? '123456'
        : type == TextInputType.url || about.contains('link')
        ? 'https://example.com'
        : 'Asha Rao';
    try {
      await tester.enterText(find.byElementPredicate((x) => x == e), text);
      await tester.pump(const Duration(milliseconds: 400));
    } catch (_) {} // out of reach: the rest still count
  }
}

final _leaves = RegExp(r'\b(sign|log) ?(out|off)\b|delete (my )?account', caseSensitive: false);

/// Something on the page that answers a tap.
class _Spot {
  _Spot(Element this.element, this.place, this.label, this.long);
  _Spot.back(this.place) : element = null, label = 'back', long = false;
  final Element? element; // none for the phone's back button
  final String place, label;
  final bool long; // pressed and held
  String get key => '$place|$label${long ? '|held' : ''}';

  Future<void> bringUp() => Scrollable.ensureVisible(element!, alignment: 0.5);
  Offset? center() {
    final element = this.element!;
    if (!element.mounted) return null;
    final box = element.renderObject;
    if (box is! RenderBox || !box.attached || !box.hasSize || box.size.isEmpty) return null;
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
    Switch(:final onChanged) => (onChanged != null, false),
    Checkbox(:final onChanged) => (onChanged != null, false),
    TextField(:final onTap) => (onTap != null, false),
    RawGestureDetector(:final gestures) => (gestures.containsKey(TapGestureRecognizer), gestures.containsKey(LongPressGestureRecognizer)),
    _ => (false, false),
  };
  double area(Element e) => switch (e.renderObject) {
    RenderBox(hasSize: true, :final size) => size.width * size.height,
    _ => 0,
  };
  final tappable = find.byWidgetPredicate((w) => answers(w) != (false, false));
  for (final e in tappable.evaluate()) {
    if (on != null && ModalRoute.of(e) != on) continue;
    // The chain of the app's own lines above it: rows of one list share it.
    final chain = <String>{?_place(e)};
    final texts = <String>[];
    e.visitAncestorElements((a) {
      if (on is PopupRoute && '${a.widget.runtimeType}'.startsWith('_ModalScope<')) return false;
      if (_place(a) case final p?) chain.add(p);
      return chain.length < 12;
    });
    void read(Element c) {
      if (c.widget case final RichText t) texts.add(t.text.toPlainText());
      if (c.widget case final Icon i) texts.add('icon ${i.semanticLabel ?? i.icon?.codePoint.toRadixString(16)}');
      c.visitChildren(read);
    }

    read(e);
    // In a sheet drawn by Flutter itself, such as a calendar, only the button
    // that goes on is worth a tap: the next thing may open after it.
    if (chain.isEmpty && (on is! PopupRoute || !RegExp(r'^(ok|done|save|set)$', caseSensitive: false).hasMatch(texts.join()))) continue;
    if (chain.isEmpty) chain.add('${_openers[on!]}');
    final place = chain.join('<');
    final label = texts.join(' ');
    // An InkWell and the GestureDetector inside it are one button. A small
    // button inside a row that can be tapped too is one of its own.
    final size = area(e);
    var (tap, hold) = answers(e.widget);
    e.visitAncestorElements((a) {
      final (t, h) = size > area(a) * 0.6 ? answers(a.widget) : (false, false);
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
  for (final m in matches) ...[m.matchedLocation, if (m is ShellRouteMatch) ..._open(m.matches)],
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
