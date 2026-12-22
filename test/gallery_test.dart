import 'dart:convert';

import 'package:app_gallery/gallery.dart';
import 'package:app_gallery/viewer.dart';
import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

Map<String, Object> shot(String state, {int width = 412, String file = 'a.png'}) =>
    {'state': state, 'width': width, 'height': 915, 'theme': 'Dark', 'textScale': 1, 'file': file};

Uint8List zip(Object? json) {
  final a = Archive()..addFile(ArchiveFile.bytes('a.png', _png));
  if (json != null) a.addFile(ArchiveFile.string('gallery.json', json is String ? json : jsonEncode(json)));
  return ZipEncoder().encodeBytes(a);
}

final sample = zip({
  'app': {'name': 'Demo', 'version': '1.0'},
  'screens': [
    {'title': 'Home', 'route': '/home', 'shots': [shot('Empty'), shot('Full'), shot('Full', width: 800)]},
    {'title': 'Sign in', 'route': '/auth', 'shots': [shot('Signed out'), shot('Full', file: 'gone.png')]},
    {'title': 'Feed', 'route': '/feed', 'shots': [shot('Full')]},
  ],
  'coverage': {'needsHelp': [{'screen': '/edit', 'reason': 'It closed itself.'}]},
});

void main() {
  test('compressed pictures remain readable after cache eviction', () {
    final archive = Archive();
    final data = Uint8List(3 * 1024 * 1024);
    final shots = <Map<String, Object>>[];
    for (var i = 0; i < 4; i++) {
      final name = '$i.png';
      shots.add(shot('Full', file: name));
      final bytes = Uint8List.fromList(data)..last = i;
      archive.addFile(ArchiveFile.bytes(name, bytes));
    }
    archive.addFile(
      ArchiveFile.string(
        'gallery.json',
        jsonEncode({
          'app': {'name': 'Stress'},
          'screens': [
            {'title': 'Home', 'route': '/', 'shots': shots},
          ],
        }),
      ),
    );
    final bytes = ZipEncoder().encodeBytes(archive);
    expect(bytes.length, lessThan(data.length));
    final g = Gallery.open(bytes);
    final all = g.screens.single.shots;
    final first = g.picture(all.first);
    expect(g.picture(all.first), same(first));
    for (var i = 1; i < all.length; i++) {
      expect(g.picture(all[i]).last, i);
    }
    final reopened = g.picture(all.first);
    expect(reopened, isNot(same(first)));
    expect(reopened.length, data.length);
    expect(reopened.last, 0);
  });

  testWidgets('image cache keys are per import and do not hold ZIP bytes', (tester) async {
    Future<Object> key(Gallery g) async {
      final s = g.screens.first.shots.first;
      await tester.pumpWidget(MaterialApp(home: Picture(g, s)));
      final image = tester.widget<Image>(find.byType(Image));
      return image.image.obtainKey(ImageConfiguration.empty);
    }

    final first = Gallery.open(sample);
    final a = await key(first);
    expect(a, same(first.screens.first.shots.first));
    expect(await key(first), same(a));
    expect(await key(Gallery.open(sample)), isNot(same(a)));
  });

  test('reads a gallery and leaves out pictures that are missing', () {
    final g = Gallery.open(sample);
    expect(g.name, 'Demo');
    expect(g.screens[1].shots, hasLength(1));
    expect(g.firstLook.state, 'Full');
    expect(g.picture(g.screens[0].shots[0]), _png);
  });

  test('a filter lands on a look that has pictures', () {
    final g = Gallery.open(sample);
    final tablet = change(g.looks, g.looks.first, Part.size, '800 × 915');
    expect((tablet.state, tablet.width), ('Full', 800));
  });

  test('says what is wrong with a file', () {
    for (final (bytes, says) in [
      (Uint8List.fromList(utf8.encode('hello')), 'gallery.zip'),
      (zip(null), 'no gallery.json'),
      (zip('{'), 'damaged'),
      (zip({'app': {'name': 'x'}, 'screens': <Object>[]}), 'no pictures'),
      (zip({'app': {'name': 'x'}, 'screens': [{'title': 'a', 'route': '/a', 'shots': [shot('Full', width: 0)]}]}), 'damaged'),
    ]) {
      expect(() => Gallery.open(bytes), throwsA(isA<GalleryError>().having((e) => e.message, 'message', contains(says))));
    }
  });

  testWidgets('a search gives each card its own picture', (tester) async {
    await tester.pumpWidget(MaterialApp(home: GalleryPage(Gallery.open(sample))));
    final home = tester.state(find.byType(Image).first);
    await tester.enterText(find.byType(TextField), 'feed');
    await tester.pump();
    expect(find.text('/home'), findsNothing);
    expect(tester.state(find.byType(Image).first), isNot(same(home)));
  });

  testWidgets('a damaged picture shows as damaged', (tester) async {
    final a = Archive()
      ..addFile(ArchiveFile.string('a.png', 'not a picture'))
      ..addFile(ArchiveFile.string('gallery.json', jsonEncode({
        'app': {'name': 'x'},
        'screens': [{'title': 'a', 'route': '/a', 'shots': [shot('Full')]}],
      })));
    await tester.pumpWidget(MaterialApp(home: GalleryPage(Gallery.open(ZipEncoder().encodeBytes(a)))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump();
    expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
  });

  testWidgets('walks from a screen into what it opens and back', (tester) async {
    final g = Gallery.open(zip({
      'app': {'name': 'Demo', 'version': '1.0'},
      'screens': [
        {'title': 'Home', 'route': '/home', 'group': 'Screens', 'shots': [shot('Full')]},
        {'title': 'Feed', 'route': '/feed', 'group': 'Screens', 'shots': [shot('Full')]},
        {'title': 'Share sheet', 'route': '/home', 'group': 'Popups', 'shots': [shot('Full')]},
        {'title': 'Saved', 'route': '/home', 'group': 'Notifications', 'shots': [shot('Full')]},
      ],
    }));
    expect(g.opensFrom(g.screens[0]).map((s) => s.title), ['Share sheet', 'Saved']);
    expect(g.openedFrom(g.screens[2])?.title, 'Home');
    await tester.pumpWidget(MaterialApp(home: ScreenPage(g, g.screens, 0, g.firstLook)));
    expect(find.text('Opens from here (2)'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Open Share sheet'));
    await tester.pumpAndSettle();
    expect(find.text('Share sheet'), findsOneWidget); // its title, at the top
    expect(find.widgetWithText(TextButton, 'Home'), findsOneWidget); // the trail
    await tester.tap(find.widgetWithText(TextButton, 'Home'));
    await tester.pumpAndSettle();
    expect(find.text('Opens from here (2)'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Home'), findsNothing);
  });

  for (final size in const [Size(360, 640), Size(1280, 800)]) {
    testWidgets('browse at ${size.width.toInt()} wide', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(home: GalleryPage(Gallery.open(sample))));
      expect(find.text('2 of 3 screens have this look'), findsOneWidget);
      await tester.ensureVisible(find.text('Home'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
      expect(find.text('/home'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft); // Full -> Empty
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 2000)); // back to the top
      await tester.pumpAndSettle();
      expect(find.text('1 of 3 screens have this look'), findsOneWidget);
    });
  }
}
