import 'dart:convert';
import 'dart:typed_data';

import 'package:app_gallery/github.dart';
import 'package:flutter_test/flutter_test.dart';

/// A pretend api.github.com: `'GET /contents/x' -> (status, body)`.
class FakeGitHub {
  FakeGitHub(this.routes);
  final Map<String, (int, Object)> routes;
  final calls = <String>[];
  final sent = <String, String?>{};
  final headers = <Map<String, String>>[];

  Future<Reply> send(String method, Uri url, Map<String, String> h, String? body) async {
    final key = '$method ${url.path.replaceFirst('/repos/me/app', '')}';
    calls.add(key);
    sent[key] = body;
    headers.add(h);
    final (status, reply) = routes[key] ?? (404, '{}');
    return (
      status: status,
      body: reply is Uint8List ? reply : Uint8List.fromList(utf8.encode(reply is String ? reply : jsonEncode(reply))),
    );
  }
}

GitHub hub(FakeGitHub f, {String? token = 't0ken'}) => GitHub('me/app', f.send, token: token, wait: Duration.zero);

void main() {
  test('reads a repo from what people paste', () {
    for (final s in [
      'me/app',
      'https://github.com/me/app',
      'github.com/me/app.git',
      'https://github.com/me/app/tree/main/x',
    ]) {
      expect(GitHub.repoFrom(s), 'me/app', reason: s);
    }
    for (final s in ['just words', '../..', 'me/..', 'evil.com/a/b']) {
      expect(GitHub.repoFrom(s), isNull, reason: s);
    }
  });

  test('fetches the saved gallery, with the token only in the header', () async {
    final zip = Uint8List.fromList([80, 75, 3, 4]);
    final f = FakeGitHub({'GET /contents/gallery.zip': (200, zip)});
    expect(await hub(f).gallery(), zip);
    expect(f.headers.single['Authorization'], 'Bearer t0ken');
    expect(f.headers.single['Accept'], 'application/vnd.github.raw');
  });

  test('a public repo needs no token', () async {
    final f = FakeGitHub({
      'GET ': (200, {'default_branch': 'main'}),
    });
    expect(await hub(f, token: ' ').gallery(), isNull);
    expect(f.headers.first.containsKey('Authorization'), isFalse);
  });

  test('says when the repo can not be seen or the token is wrong', () async {
    await expectLater(
      hub(FakeGitHub({})).gallery(),
      throwsA(isA<GitHubError>().having((e) => e.message, 'message', contains('Could not find me/app'))),
    );
    await expectLater(
      hub(FakeGitHub({'GET /contents/gallery.zip': (401, '{}')})).gallery(),
      throwsA(isA<GitHubError>().having((e) => e.message, 'message', contains('did not accept'))),
    );
  });

  final repo = {
    'default_branch': 'main',
    'permissions': {'push': true},
  };
  final tree = {
    'tree': [
      {'path': 'pubspec.yaml'},
      {'path': 'app/pubspec.yaml'},
      {'path': 'app/example/pubspec.yaml'},
    ],
  };

  test('sets up: finds the go_router app, adds the workflow and starts it', () async {
    final f = FakeGitHub({
      'GET ': (200, repo),
      'GET /git/trees/main': (200, tree),
      'GET /contents/pubspec.yaml': (200, 'name: tools\n'),
      'GET /contents/app/pubspec.yaml': (200, 'name: app\ndependencies:\n  go_router: ^14.0.0\n'),
      'PUT /contents/.github/workflows/appgallery.yml': (201, '{}'),
      'POST /actions/workflows/appgallery.yml/dispatches': (204, ''),
    });
    await hub(f).setUp();
    final put = jsonDecode(f.sent['PUT /contents/.github/workflows/appgallery.yml']!) as Map;
    final yaml = utf8.decode(base64Decode(put['content'] as String));
    expect(yaml, contains('app-dir: "app"'));
    expect(yaml, contains('Martial-Gautam/AppGallery@v0.2.0'));
    expect(put['branch'], 'main');
    expect(f.calls.last, 'POST /actions/workflows/appgallery.yml/dispatches');
  });

  test('a workflow already there is started, not added again', () async {
    final f = FakeGitHub({
      'GET ': (200, repo),
      'GET /contents/.github/workflows/appgallery.yml': (200, '{}'),
      'POST /actions/workflows/appgallery.yml/dispatches': (204, ''),
    });
    await hub(f).setUp();
    expect(f.calls.where((c) => c.startsWith('PUT')), isEmpty);
  });

  test('an odd app folder is quoted in the workflow', () {
    expect(workflow('my app: #2'), contains('app-dir: "my app: #2"'));
  });

  test('a protected branch is named, not blamed on the token', () async {
    final f = FakeGitHub({
      'GET ': (200, repo),
      'GET /contents/.github/workflows/appgallery.yml': (404, '{}'),
      'GET /git/trees/main': (
        200,
        {
          'tree': [
            {'path': 'pubspec.yaml'},
          ],
        },
      ),
      'GET /contents/pubspec.yaml': (200, 'dependencies:\n  go_router: any\n'),
      'PUT /contents/.github/workflows/appgallery.yml': (409, '{}'),
    });
    await expectLater(
      hub(f).setUp(),
      throwsA(isA<GitHubError>().having((e) => e.message, 'message', contains('protected'))),
    );
  });

  test('a read-only token gets the workflow to copy instead', () async {
    final f = FakeGitHub({
      'GET ': (
        200,
        {
          'default_branch': 'main',
          'permissions': {'push': false},
        },
      ),
    });
    await expectLater(hub(f).setUp(), throwsA(isA<GitHubError>().having((e) => e.needsWrite, 'needsWrite', isTrue)));
  });

  test('an app without go_router is turned away before anything is written', () async {
    final f = FakeGitHub({
      'GET ': (200, repo),
      'GET /git/trees/main': (
        200,
        {
          'tree': [
            {'path': 'pubspec.yaml'},
          ],
        },
      ),
      'GET /contents/pubspec.yaml': (200, 'name: app\n'),
    });
    await expectLater(
      hub(f).setUp(),
      throwsA(isA<GitHubError>().having((e) => e.message, 'message', contains('go_router'))),
    );
    expect(f.calls.where((c) => !c.startsWith('GET')), isEmpty);
  });

  test('reads the newest run', () async {
    final f = FakeGitHub({
      'GET /actions/workflows/appgallery.yml/runs': (
        200,
        {
          'workflow_runs': [
            {'status': 'completed', 'conclusion': 'success', 'html_url': 'https://github.com/me/app/actions/runs/1'},
          ],
        },
      ),
    });
    final run = (await hub(f).lastRun())!;
    expect((run.done, run.worked), (true, true));
    expect(await hub(FakeGitHub({})).lastRun(), isNull);
  });
}
