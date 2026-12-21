import 'dart:io';
import 'dart:ui' as ui;

import 'package:app_gallery/connect.dart';
import 'package:app_gallery/gallery.dart';
import 'package:app_gallery/style.dart';
import 'package:app_gallery/viewer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'gallery_test.dart' show shot, zip;

void main() {
  test('accepts integral Flutter dimensions without rounding fractions', () {
    Gallery open(num width) => Gallery.open(
      zip({
        'app': {'name': 'Sample'},
        'screens': [
          {
            'title': 'Page',
            'route': '/',
            'shots': [
              {...shot('Full'), 'width': width, 'height': 915.0},
            ],
          },
        ],
      }),
    );
    expect(open(412.0).firstLook.width, 412);
    expect(() => open(412.5), throwsA(isA<GalleryError>()));
  });

  testWidgets('all six state filters fit a tablet and remain selectable', (
    tester,
  ) async {
    final looks = [
      for (final state in [
        'Full',
        'Empty',
        'Loading',
        'Error',
        'Offline',
        'Signed out',
      ])
        (state: state, width: 412, height: 915, theme: 'Light', text: 1.0),
    ];
    Look? selected;
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTable,
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Filters(
              looks: looks,
              look: looks.first,
              onChanged: (value) => selected = value,
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Signed out'));
    expect(selected, looks.last);
  });

  final path = Platform.environment['RELEASE_GALLERY'];
  testWidgets('release ZIP decodes and opens from a repo link', (tester) async {
    final bytes = File(path!).readAsBytesSync();
    final gallery = Gallery.open(bytes);
    expect(gallery.screens, isNotEmpty);
    await tester.runAsync(() async {
      for (final page in gallery.screens) {
        for (final shot in page.shots) {
          final codec = await ui.instantiateImageCodec(gallery.picture(shot));
          final image = (await codec.getNextFrame()).image;
          expect(image.width, greaterThan(0));
          expect(image.height, greaterThan(0));
          image.dispose();
          codec.dispose();
        }
      }
    });
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = Platform.environment['RELEASE_REPO'] ?? 'example/reference';
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTable,
        home: StartPage(
          deepLink: 'repo=${Uri.encodeComponent(repo)}',
          send: (method, url, headers, body) async {
            expect(method, 'GET');
            expect(
              url,
              Uri.https('api.github.com', '/repos/$repo/contents/gallery.zip', {
                'ref': 'appgallery',
              }),
            );
            return (status: 200, body: bytes);
          },
          openLink: (_) {},
          chooseFile: (_) {},
          listenForDrops: ({required over, required opened}) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(GalleryPage), findsOneWidget);
    expect(find.text('${gallery.name} ${gallery.version}'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, skip: path == null);
}
