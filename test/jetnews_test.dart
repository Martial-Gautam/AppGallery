import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:app_gallery/gallery.dart';
import 'package:app_gallery/viewer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final path =
      Platform.environment['ANDROID_GALLERY'] ??
      Platform.environment['JETNEWS_GALLERY'];
  final sample = Platform.environment['ANDROID_SAMPLE'] ?? 'JetNews';
  testWidgets(
    '$sample opens in the viewer with the expected destinations and variants',
    (tester) async {
      final gallery = Gallery.open(File(path!).readAsBytesSync());
      expect(gallery.name.toLowerCase(), sample.toLowerCase());
      expect(gallery.version, sample == 'Notly' ? '0.2.0' : startsWith('1.0'));
      final routes = gallery.screens
          .where((s) => s.group == 'Screens')
          .map((s) => s.route);
      final report = File(path).parent.uri.resolve('report.json');
      final metrics =
          jsonDecode(File.fromUri(report).readAsStringSync()) as Map;
      final nav = metrics['navigation'] as Map;
      expect(nav['adapter'], switch (sample) {
        'JetNews' => 'navigation3',
        'Notly' => 'tabs',
        _ => 'compose',
      });
      expect(nav['unresolved'], gallery.needsHelp.length);
      final fixtures = metrics['fixtures'] as Map;
      expect(
        fixtures['unsupported'],
        containsAll(['offline', 'loading', 'signedOut', 'error']),
      );
      if (sample != 'RouteChecks') {
        expect(gallery.needsHelp, isEmpty);
        expect(fixtures['unsupported'], contains('empty'));
        expect(fixtures['adapter'], isNull);
        expect(metrics['states'].keys, ['full']);
      }
      switch (sample) {
        case 'Notly':
          expect(
            routes,
            unorderedEquals([
              '/',
              '/search',
              '/ask',
              '/library',
              '/detail',
              '/settings',
            ]),
          );
          expect(nav['destinations'], 3);
          expect(metrics['pictures'], 11);
          final pictures = gallery.screens.map(
            (s) => gallery.picture(s.shots.first),
          );
          expect(pictures.map(base64Encode).toSet(), hasLength(6));
        case 'JetNews':
          expect(
            routes,
            unorderedEquals([
              '/',
              '/interests',
              '/post',
              '/post-2',
              '/post-3',
              '/post-4',
              '/post-5',
            ]),
          );
          expect(nav['detailReplayed'], true);
          expect(nav['dialogReplayed'], true);
          expect(metrics['pictures'], 13);
          final dialog = gallery.screens.singleWhere(
            (s) => s.group == 'Popups',
          );
          expect(gallery.openedFrom(dialog)?.route, startsWith('/post'));
        case 'Jetsnack':
          expect(nav['controllers'], greaterThanOrEqualTo(2));
          expect(nav['detailReplayed'], true);
          expect(
            routes,
            containsAll([
              '/',
              '/snack',
              '/home-search',
              '/home-cart',
              '/home-profile',
            ]),
          );
        case 'Reply':
          expect(
            routes,
            unorderedEquals(['/', '/direct-messages', '/articles', '/groups']),
          );
        case 'RouteChecks':
          expect(routes, unorderedEquals(['/', '/item', '/book', '/library']));
          expect(fixtures['adapter'], 'supabase');
          expect(fixtures['reads'].keys, unorderedEquals(['full', 'empty']));
          expect(metrics['fullVsEmpty'], {'comparable': 4, 'sameText': 3});
          for (final route in ['/library', '/book']) {
            final page = gallery.screens.singleWhere((s) => s.route == route);
            expect(page.shots.map((s) => s.look.state), ['Full', 'Empty']);
            final full = gallery.picture(page.shots.first);
            final empty = gallery.picture(page.shots.last);
            expect(
              empty,
              route == '/book' ? equals(full) : isNot(equals(full)),
            );
          }
          expect(nav['detailReplayed'], true);
          expect(nav['fixtures'], 1);
          expect(
            {for (final issue in gallery.needsHelp) issue.screen: issue.reason},
            {
              '/private': 'Redirected',
              '/absent': 'Missing data',
              '/unknown': 'Missing data',
            },
          );
          final sheet = gallery.screens.singleWhere(
            (s) => s.title == 'Bottom sheet',
          );
          expect(gallery.openedFrom(sheet)?.route, '/');
        default:
          fail('Unexpected navigation sample');
      }
      final home = gallery.screens.firstWhere((s) => s.route == '/');
      expect(
        home.shots.map((s) => s.look.theme),
        containsAll(['Light', 'Dark']),
      );
      expect(home.shots.any((s) => s.look.width == 800), isTrue);
      expect(home.shots.any((s) => s.look.text == 2), isTrue);
      final small = home.shots.singleWhere((s) => s.look.width == 360);
      await tester.runAsync(() async {
        for (final shot in gallery.screens.expand((s) => s.shots)) {
          final codec = await ui.instantiateImageCodec(gallery.picture(shot));
          final image = (await codec.getNextFrame()).image;
          expect(image.width, shot.look.width * 2);
          expect(image.height, shot.look.height * 2);
          if (sample == 'Jetsnack' &&
              home.shots.contains(shot) &&
              shot.look.width == 412 &&
              shot.look.height == 915) {
            // The pinned launcher can settle while the Chips image is
            // still a solid placeholder. Sample inside the circle, away from text.
            final pixels = (await image.toByteData())!;
            final colors = <int>{};
            for (var y = 1060; y < 1180; y += 6) {
              for (var x = 108; x < 228; x += 6) {
                colors.add(pixels.getUint32((y * image.width + x) * 4));
              }
            }
            expect(
              colors.length,
              greaterThan(40),
              reason: 'Missing Chips thumbnail',
            );
          }
          if (sample == 'JetNews' &&
              (shot == small ||
                  (home.shots.contains(shot) && shot.look.width == 915))) {
            // The pinned fixture's story artwork has a broad palette. A toolbar
            // with a spinner decoded correctly but had only 11 sampled colors.
            final pixels = (await image.toByteData())!;
            final colors = <int>{};
            for (var y = 0; y < image.height; y += 23) {
              for (var x = 0; x < image.width; x += 17) {
                colors.add(pixels.getUint32((y * image.width + x) * 4));
              }
            }
            expect(
              colors.length,
              greaterThan(40),
              reason: 'Jetnews feed is missing',
            );
          }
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
