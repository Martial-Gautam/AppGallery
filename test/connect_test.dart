import 'package:app_gallery/connect.dart';
import 'package:app_gallery/style.dart';
import 'package:app_gallery/viewer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'gallery_test.dart' show sample;
import 'github_test.dart' show FakeGitHub;

void main() {
  late List<Uri> links;

  Future<void> connect(
    WidgetTester tester,
    FakeGitHub f, {
    String repo = 'me/app',
    String token = '',
  }) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    links = [];
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTable,
        home: StartPage(
          send: f.send,
          openLink: links.add,
          chooseFile: (_) {},
          listenForDrops: ({required over, required opened}) {},
        ),
      ),
    );
    await tester.enterText(find.widgetWithText(TextField, 'GitHub repo'), repo);
    await tester.enterText(
      find.widgetWithText(TextField, 'Token (optional)'),
      token,
    );
    await tester.tap(find.text('Open'));
    // A running watch keeps its progress bar moving, so it never settles.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> arrive(WidgetTester tester, FakeGitHub f, String link) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTable,
        home: StartPage(
          send: f.send,
          openLink: (_) {},
          chooseFile: (_) {},
          listenForDrops: ({required over, required opened}) {},
          deepLink: link,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('#sample opens the sample', (tester) async {
    await arrive(
      tester,
      FakeGitHub({
        'GET /repos/$sampleRepo/contents/gallery.zip': (200, sample),
      }),
      'sample',
    );
    expect(find.byType(GalleryPage), findsOneWidget);
  });

  testWidgets('#repo= fills the repo and opens it', (tester) async {
    final f = FakeGitHub({'GET /contents/gallery.zip': (200, sample)});
    await arrive(tester, f, 'repo=me%2Fapp');
    expect(find.byType(GalleryPage), findsOneWidget);
  });

  testWidgets('a broken #repo= link leaves the field empty', (tester) async {
    await arrive(tester, FakeGitHub({}), 'repo=%E0%A4');
    expect(find.byType(GalleryPage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the name leads back to the product page', (tester) async {
    var home = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTable,
        home: StartPage(
          send: FakeGitHub({}).send,
          openLink: (_) {},
          chooseFile: (_) {},
          listenForDrops: ({required over, required opened}) {},
          goHome: () => home++,
        ),
      ),
    );
    await tester.tap(find.text('Screenwalk'));
    expect(home, 1);
  });

  testWidgets('a saved gallery opens', (tester) async {
    await connect(
      tester,
      FakeGitHub({'GET /contents/gallery.zip': (200, sample)}),
    );
    expect(find.byType(GalleryPage), findsOneWidget);
  });

  testWidgets('a repo without a gallery or a run offers Set up', (
    tester,
  ) async {
    await connect(
      tester,
      FakeGitHub({
        'GET ': (200, {'default_branch': 'main'}),
      }),
    );
    expect(find.widgetWithText(FilledButton, 'Set up'), findsOneWidget);
  });

  testWidgets('a token that can only read gets the workflow to copy', (
    tester,
  ) async {
    final f = FakeGitHub({
      'GET ': (
        200,
        {
          'default_branch': 'main',
          'permissions': {'push': false},
        },
      ),
      'GET /git/trees/main': (
        200,
        {
          'tree': [
            {'path': 'pubspec.yaml'},
          ],
        },
      ),
      'GET /contents/pubspec.yaml': (
        200,
        'name: app\ndependencies:\n  go_router: ^14.0.0\n',
      ),
    });
    await connect(tester, f, token: 'read-only');
    await tester.tap(find.widgetWithText(FilledButton, 'Set up'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Martial-Gautam/AppGallery@v0.2.0'),
      findsOneWidget,
    );
    expect(find.byTooltip('Copy workflow'), findsOneWidget);
    await tester.tap(find.text('Create the file on GitHub'));
    expect(
      links.single.toString(),
      'https://github.com/me/app/new/main?filename=.github/workflows/appgallery.yml',
    );
  });

  testWidgets('a wrong token is said plainly, and stays out of links', (
    tester,
  ) async {
    await connect(
      tester,
      FakeGitHub({'GET /contents/gallery.zip': (401, '{}')}),
      token: 'wr0ng',
    );
    expect(find.textContaining('did not accept this token'), findsOneWidget);
    expect(links, isEmpty);
  });

  testWidgets('a repo name that can not be read asks again', (tester) async {
    final f = FakeGitHub({});
    await connect(tester, f, repo: 'just words');
    expect(find.textContaining('owner/name'), findsWidgets);
    expect(f.calls, isEmpty);
  });

  testWidgets('a run in progress is watched until its gallery opens', (
    tester,
  ) async {
    const run = 'https://github.com/me/app/actions/runs/1';
    final f = FakeGitHub({
      'GET ': (200, {'default_branch': 'main'}),
      'GET /actions/workflows/appgallery.yml/runs': (
        200,
        {
          'workflow_runs': [
            {'status': 'in_progress', 'conclusion': null, 'html_url': run},
          ],
        },
      ),
    });
    await connect(tester, f, token: 't0ken');
    expect(find.text('Taking pictures of every screen'), findsOneWidget);
    await tester.tap(find.text('Watch it on GitHub'));
    expect(links.single.toString(), run);

    f.routes['GET /actions/workflows/appgallery.yml/runs'] = (
      200,
      {
        'workflow_runs': [
          {'status': 'completed', 'conclusion': 'success', 'html_url': run},
        ],
      },
    );
    f.routes['GET /contents/gallery.zip'] = (200, sample);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(find.byType(GalleryPage), findsOneWidget);
  });

  testWidgets('a failed run links to its log and offers to try again', (
    tester,
  ) async {
    final f = FakeGitHub({
      'GET ': (200, {'default_branch': 'main'}),
      'GET /actions/workflows/appgallery.yml/runs': (
        200,
        {
          'workflow_runs': [
            {
              'status': 'completed',
              'conclusion': 'failure',
              'html_url': 'https://github.com/me/app/actions/runs/2',
            },
          ],
        },
      ),
    });
    await connect(tester, f, token: 't0ken');
    expect(
      find.textContaining('stopped before the gallery was ready'),
      findsOneWidget,
    );
    expect(find.text('See the run log'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Try again'), findsOneWidget);
  });

  testWidgets('after Set up, an older failed run waits for the new one', (
    tester,
  ) async {
    final f = FakeGitHub({
      'GET ': (
        200,
        {
          'default_branch': 'main',
          'permissions': {'push': true},
        },
      ),
      'GET /contents/.github/workflows/appgallery.yml': (200, '{}'),
      'POST /actions/workflows/appgallery.yml/dispatches': (204, ''),
      'GET /actions/workflows/appgallery.yml/runs': (
        200,
        {
          'workflow_runs': [
            {
              'status': 'completed',
              'conclusion': 'failure',
              'html_url': 'https://github.com/me/app/actions/runs/2',
            },
          ],
        },
      ),
    });
    await connect(tester, f, token: 't0ken');
    await tester.tap(find.widgetWithText(FilledButton, 'Try again'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Starting the run'), findsOneWidget);
    expect(find.textContaining('stopped before'), findsNothing);
    await tester.pumpWidget(const SizedBox()); // ends the watch
  });

  testWidgets('a token added after Open is the one Set up uses', (
    tester,
  ) async {
    final f = FakeGitHub({
      'GET ': (
        200,
        {
          'default_branch': 'main',
          'permissions': {'push': true},
        },
      ),
      'GET /contents/.github/workflows/appgallery.yml': (200, '{}'),
      'POST /actions/workflows/appgallery.yml/dispatches': (204, ''),
    });
    await connect(tester, f);
    expect(f.headers.first.containsKey('Authorization'), isFalse);
    await tester.enterText(
      find.widgetWithText(TextField, 'Token (optional)'),
      't0ken',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Set up'));
    await tester.pump();
    expect(
      f.calls,
      contains('POST /actions/workflows/appgallery.yml/dispatches'),
    );
    expect(f.headers.last['Authorization'], 'Bearer t0ken');
    await tester.pumpWidget(const SizedBox()); // ends the watch
  });

  testWidgets('the workflow box fits a phone at twice the text size', (
    tester,
  ) async {
    final f = FakeGitHub({
      'GET ': (
        200,
        {
          'default_branch': 'main',
          'permissions': {'push': false},
        },
      ),
      'GET /git/trees/main': (
        200,
        {
          'tree': [
            {'path': 'pubspec.yaml'},
          ],
        },
      ),
      'GET /contents/pubspec.yaml': (
        200,
        'name: app\ndependencies:\n  go_router: ^14.0.0\n',
      ),
    });
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTable,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: StartPage(
          send: f.send,
          openLink: (_) {},
          chooseFile: (_) {},
          listenForDrops: ({required over, required opened}) {},
        ),
      ),
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'GitHub repo'),
      'me/app',
    );
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Open'));
    await tester.tap(find.widgetWithText(FilledButton, 'Open'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Set up'));
    await tester.tap(find.widgetWithText(FilledButton, 'Set up'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Copy workflow'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
