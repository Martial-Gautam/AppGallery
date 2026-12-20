import 'dart:convert';
import 'dart:typed_data';

typedef Reply = ({int status, Uint8List body});

/// One HTTP request. The page passes the browser's fetch; tests pass a fake.
typedef Send = Future<Reply> Function(String method, Uri url, Map<String, String> headers, String? body);

/// Why GitHub said no, in words for the person using the page.
class GitHubError implements Exception {
  const GitHubError(this.message, {this.needsWrite = false});
  final String message;

  /// The token can read but not set the repo up: show the workflow to copy.
  final bool needsWrite;
}

/// The newest run of the Screenwalk workflow.
class Run {
  const Run(this.status, this.conclusion, this.url);
  final String status; // queued, in_progress, completed…
  final String? conclusion; // success, failure, cancelled… once completed
  final String url;

  bool get done => status == 'completed';
  bool get worked => conclusion == 'success';
}

/// A page where GitHub makes a token with exactly what [GitHub.setUp] needs.
final tokenPage = Uri.https('github.com', '/settings/personal-access-tokens/new', {
  'name': 'Screenwalk',
  'description': 'Lets the Screenwalk page set up and open the gallery of one repo.',
  'expires_in': '30',
  'contents': 'write',
  'workflows': 'write',
  'actions': 'write',
});

const _workflowPath = '.github/workflows/appgallery.yml';

/// The workflow [GitHub.setUp] adds, for an app in [appDir].
String workflow(String appDir) =>
    '''
name: Screenwalk
on: workflow_dispatch
permissions:
  contents: write # saves the gallery on the "appgallery" branch
jobs:
  gallery:
    runs-on: ubuntu-latest
    timeout-minutes: 90
    steps:
      - uses: actions/checkout@v7
        with: { persist-credentials: false }
      - uses: Martial-Gautam/AppGallery@v0.2.0${appDir == '.' ? '' : '\n        with:\n          app-dir: ${jsonEncode(appDir)}'}
''';

/// One repo on GitHub. Talks to api.github.com only; the token never leaves
/// this object.
class GitHub {
  GitHub(this.repo, this._send, {String? token, this.wait = const Duration(seconds: 3)})
    : _token = (token?.trim().isEmpty ?? true) ? null : token!.trim();

  /// `owner/name`.
  final String repo;
  final Send _send;
  final String? _token;

  /// Between tries while GitHub catches up with a new workflow file.
  final Duration wait;

  /// `owner/name` from what someone typed or pasted, such as a repo link.
  static String? repoFrom(String input) {
    // An owner has no dots, so neither "../.." nor another site's link passes.
    final m = RegExp(
      r'^(?:https?://)?(?:www\.)?(?:github\.com/)?([A-Za-z0-9-]+)/([\w.-]+?)(?:\.git)?(?:[/?#].*)?$',
    ).firstMatch(input.trim());
    return m == null || m[2] == '.' || m[2] == '..' ? null : '${m[1]}/${m[2]}';
  }

  Future<Reply> _call(String method, String path, {Map<String, String>? query, Object? json, bool raw = false}) async {
    final Reply r;
    try {
      r = await _send(method, Uri.https('api.github.com', '/repos/$repo$path', query), {
        'Accept': raw ? 'application/vnd.github.raw' : 'application/vnd.github+json',
        'X-GitHub-Api-Version': '2022-11-28',
        'Authorization': ?(_token == null ? null : 'Bearer $_token'),
      }, json == null ? null : jsonEncode(json));
    } catch (_) {
      throw const GitHubError('Could not reach GitHub. Check your connection and try again.');
    }
    if (r.status == 401) {
      throw const GitHubError('GitHub did not accept this token. Check it, or make a new one.');
    }
    if (r.status == 429 || (r.status == 403 && _text(r).contains('rate limit'))) {
      throw GitHubError(
        _token == null
            ? 'GitHub limits visits without a token. Add a token, or try again in an hour.'
            : 'GitHub asks to slow down. Try again in a few minutes.',
      );
    }
    return r;
  }

  static String _text(Reply r) => utf8.decode(r.body, allowMalformed: true);
  static Map<String, dynamic> _json(Reply r) => jsonDecode(_text(r)) as Map<String, dynamic>;

  /// The repo's default branch, once GitHub has been asked about the repo.
  String? branch;

  Future<Map<String, dynamic>> _repo() async {
    final r = await _call('GET', '');
    if (r.status == 200) {
      final info = _json(r);
      branch = info['default_branch'] as String;
      return info;
    }
    throw GitHubError(
      _token == null
          ? 'Could not find $repo. For a private repo, add a token.'
          : 'Could not find $repo with this token. Check the name, and that the token includes this repo.',
    );
  }

  /// The gallery saved on the `appgallery` branch, or null when there is none yet.
  Future<Uint8List?> gallery() async {
    final r = await _call('GET', '/contents/gallery.zip', query: {'ref': 'appgallery'}, raw: true);
    if (r.status == 200) return r.body;
    if (r.status != 404) throw const GitHubError('GitHub could not send the gallery. Try again.');
    await _repo(); // says so when the repo itself can't be seen
    return null;
  }

  /// The newest run of the Screenwalk workflow, or null when it has none.
  Future<Run?> lastRun() async {
    final r = await _call('GET', '/actions/workflows/appgallery.yml/runs', query: {'per_page': '1'});
    if (r.status == 404) return null;
    if (r.status != 200) throw const GitHubError('Could not see the workflow runs. The token needs Actions access.');
    final runs = _json(r)['workflow_runs'] as List;
    if (runs.isEmpty) return null;
    final run = runs.first as Map<String, dynamic>;
    return Run(run['status'] as String, run['conclusion'] as String?, run['html_url'] as String);
  }

  /// The folder of the app's pubspec.yaml, found in the repo's files.
  Future<String> _appDir(String branch) async {
    final r = await _call('GET', '/git/trees/$branch', query: {'recursive': '1'});
    if (r.status != 200) throw const GitHubError('Could not read the files of this repo.');
    final tree = _json(r);
    if (tree['truncated'] == true) {
      throw const GitHubError(
        'This repo is too big to look through here. Add the workflow yourself, with app-dir set to the app folder.',
        needsWrite: true,
      );
    }
    final specs = [
      for (final f in tree['tree'] as List)
        if (f['path'] case final String p when p == 'pubspec.yaml' || p.endsWith('/pubspec.yaml'))
          if (!RegExp(r'(^|/)(example|test|\.[^/]*)/').hasMatch(p)) p,
    ]..sort((a, b) => a.length - b.length);
    for (final p in specs.take(5)) {
      final spec = await _call('GET', '/contents/$p', query: {'ref': branch}, raw: true);
      if (spec.status == 200 && RegExp(r'^\s+go_router:', multiLine: true).hasMatch(_text(spec))) {
        return p == 'pubspec.yaml' ? '.' : p.substring(0, p.length - '/pubspec.yaml'.length);
      }
    }
    throw GitHubError(
      specs.isEmpty
          ? 'This repo has no Flutter app. Screenwalk works with Flutter apps.'
          : 'Screenwalk finds screens through go_router, and this app does not use it yet.',
    );
  }

  /// The workflow this repo needs, for someone to add by hand.
  Future<String> workflowFile() async => workflow(await _appDir(branch ?? (await _repo())['default_branch'] as String));

  /// Adds the Screenwalk workflow when it is missing, then starts it.
  Future<void> setUp() async {
    final info = await _repo();
    final branch = info['default_branch'] as String;
    if (_token == null) {
      throw const GitHubError('Add a token that can write to this repo to set it up.', needsWrite: true);
    }
    if ((info['permissions'] as Map?)?['push'] != true) {
      throw const GitHubError(
        'This token can only read the repo. Make one that can write, or add the workflow yourself.',
        needsWrite: true,
      );
    }
    final have = await _call('GET', '/contents/$_workflowPath', query: {'ref': branch});
    if (have.status != 200 && have.status != 404) {
      throw const GitHubError('Could not look for the workflow. Try again.');
    }
    if (have.status == 404) {
      final put = await _call(
        'PUT',
        '/contents/$_workflowPath',
        json: {
          'message': 'Add the Screenwalk workflow',
          'content': base64Encode(utf8.encode(workflow(await _appDir(branch)))),
          'branch': branch,
        },
      );
      if (put.status == 409 || put.status == 422) {
        throw GitHubError(
          'GitHub did not take the workflow on $branch, which may be protected. Add it yourself through a pull request.',
          needsWrite: true,
        );
      }
      if (put.status != 201) {
        throw const GitHubError(
          'GitHub did not let this token add the workflow. It needs write access to Contents and Workflows.',
          needsWrite: true,
        );
      }
    }
    // A new workflow takes GitHub a few seconds to notice.
    for (var i = 0; ; i++) {
      final go = await _call('POST', '/actions/workflows/appgallery.yml/dispatches', json: {'ref': branch});
      if (go.status == 204) return;
      if (go.status == 403) {
        throw const GitHubError(
          'The workflow is in the repo, but this token can not start it. Give it Actions write access, or start it on GitHub.',
          needsWrite: true,
        );
      }
      if (i == 9) {
        throw const GitHubError('GitHub did not start the workflow. Start it from the Actions page of the repo.');
      }
      await Future<void>.delayed(wait);
    }
  }
}
