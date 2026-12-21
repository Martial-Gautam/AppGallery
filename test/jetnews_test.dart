import 'dart:io';
import 'dart:ui' as ui;

import 'package:app_gallery/gallery.dart';
import 'package:app_gallery/viewer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final path = Platform.environment['JETNEWS_GALLERY'];
  testWidgets(
    'Jetnews opens in the viewer with article dialogs and home variants',
    (tester) async {
      final gallery = Gallery.open(File(path!).readAsBytesSync());
      expect(gallery.name.toLowerCase(), 'jetnews');
      expect(gallery.version, startsWith('1.0'));
      final routes = gallery.screens
          .where((s) => s.group == 'Screens')
          .map((s) => s.route);
      expect(routes, containsAll(['/', '/interests', '/post']));
      final dialog = gallery.screens.firstWhere((s) => s.group == 'Popups');
      expect(gallery.openedFrom(dialog)?.route, startsWith('/post'));
      final home = gallery.screens.firstWhere((s) => s.route == '/');
      expect(
        home.shots.map((s) => s.look.theme),
        containsAll(['Light', 'Dark']),
      );
      expect(home.shots.any((s) => s.look.width == 800), isTrue);
      expect(home.shots.any((s) => s.look.text == 2), isTrue);
      await tester.runAsync(() async {
        for (final shot in gallery.screens.expand((s) => s.shots)) {
          final codec = await ui.instantiateImageCodec(gallery.picture(shot));
          final image = (await codec.getNextFrame()).image;
          expect(image.width, shot.look.width * 2);
          expect(image.height, shot.look.height * 2);
          image.dispose();
          codec.dispose();
        }
      });
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(MaterialApp(home: GalleryPage(gallery)));
      await tester.pumpAndSettle();
      expect(find.text('${gallery.name} ${gallery.version}'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    skip: path == null,
  );
}
