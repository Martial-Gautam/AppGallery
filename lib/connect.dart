import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'gallery.dart';
import 'github.dart';
import 'style.dart';
import 'viewer.dart';

typedef Opened = void Function(Future<Uint8List> file);

/// The repo whose own gallery is the sample.
const sampleRepo = 'Martial-Gautam/AppGallery';

enum _Phase { idle, looking, setUp, starting, running, failed, copy }

/// The front door: connect a GitHub repo, try the sample, or open a file.
/// Everything that needs the browser comes in from main.dart, so this page
/// can be tested away from one.
class StartPage extends StatefulWidget {
  const StartPage({
    super.key,
    required this.send,
    required this.openLink,
    required this.chooseFile,
    required this.listenForDrops,
    this.deepLink = '',
    this.goHome,
  });

  final Send send;
  final void Function(Uri url) openLink;
  final void Function(Opened opened) chooseFile;
  final void Function({
    required void Function(bool) over,
    required Opened opened,
  })
  listenForDrops;

  /// `sample` opens the sample; `repo=owner/name` opens that repo.
  final String deepLink;

  /// Opens the product page; null leaves the name as plain text.
  final VoidCallback? goHome;

  @override
  State<StartPage> createState() => _StartPageState();
}

class _StartPageState extends State<StartPage> {
  final _repo = TextEditingController();
  final _token = TextEditingController();

  var _phase = _Phase.idle;
  GitHub? _hub;
  Run? _run;
  String? _error, _repoError, _fileError;
  Future<String>? _yaml;
  bool _over = false, _opening = false;

  /// Only the newest Open, Set up or file is acted on.
  int _turn = 0;
  Timer? _timer;
  Duration _every = const Duration(seconds: 10);

  /// Set up was pressed, and its run has yet to show up.
  bool _starting = false;

  /// A run was seen going, so a finished run is this one.
  bool _watched = false;
  int _waits = 0;

  @override
  void initState() {
    super.initState();
    widget.listenForDrops(
      over: (v) => setState(() => _over = v),
      opened: _open,
    );
    final link = widget.deepLink;
    if (link == 'sample') {
      WidgetsBinding.instance.addPostFrameCallback((_) => _sample());
    } else if (link.startsWith('repo=')) {
      try {
        _repo.text = Uri.decodeComponent(link.substring(5));
        WidgetsBinding.instance.addPostFrameCallback((_) => _connect());
      } on FormatException catch (_) {}
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _repo.dispose();
    _token.dispose();
    super.dispose();
  }

  int _begin(_Phase phase) {
    _timer?.cancel();
    setState(() {
      _phase = phase;
      _error = null;
    });
    return ++_turn;
  }

  bool _stale(int turn) => !mounted || turn != _turn;

  Future<void> _connect() async {
    final repo = GitHub.repoFrom(_repo.text);
    if (repo == null) {
      setState(
        () => _repoError =
            'Type the repo as owner/name, or paste its GitHub link.',
      );
      return;
    }
    final hub = _client(repo);
    _repoError = null;
    _starting = _watched = false;
    _waits = 0;
    final turn = _begin(_Phase.looking);
    await _guard(turn, hub, () async {
      final bytes = await hub.gallery();
      if (_stale(turn)) return;
      if (bytes != null) return _show(bytes);
      await _follow(turn, hub, await hub.lastRun());
    });
  }

  /// A client with the token as the field has it now, which may be newer
  /// than at Open: Set up often comes right after making a token.
  GitHub _client(String repo) {
    // Without a token GitHub allows 60 calls an hour.
    _every = Duration(seconds: _token.text.trim().isEmpty ? 90 : 10);
    return _hub = GitHub(repo, widget.send, token: _token.text);
  }

  Future<void> _setUp() async {
    final hub = _client(_hub!.repo);
    final turn = _begin(_Phase.starting);
    await _guard(turn, hub, () async {
      await hub.setUp();
      if (_stale(turn)) return;
      _starting = true;
      _waits = 0;
      await _follow(turn, hub, await hub.lastRun());
    });
  }

  Future<void> _guard(
    int turn,
    GitHub hub,
    Future<void> Function() work,
  ) async {
    try {
      await work();
    } on GitHubError catch (e) {
      if (_stale(turn)) return;
      setState(() {
        _error = e.message;
        _phase = e.needsWrite ? _Phase.copy : _Phase.idle;
        if (e.needsWrite) _yaml = hub.workflowFile();
      });
    } catch (_) {
      // A reply GitHub would not normally send.
      if (_stale(turn)) return;
      setState(() {
        _error = 'GitHub sent an answer this page could not read. Try again.';
        _phase = _Phase.idle;
      });
    }
  }

  /// Decides what [run] means, and keeps watching while it goes.
  Future<void> _follow(int turn, GitHub hub, Run? run) async {
    if (_stale(turn)) return;
    if (run != null && !run.done) {
      _starting = false;
      _watched = true;
      _waits = 0;
    } else if (run == null && !_starting) {
      return setState(() => _phase = _Phase.setUp);
    } else if (run != null && run.worked) {
      final bytes = await hub.gallery();
      if (_stale(turn)) return;
      if (bytes != null) return _show(bytes);
      if (!_watched && !_starting) return setState(() => _phase = _Phase.setUp);
    } else if (run != null && !_starting) {
      return setState(() {
        _phase = _Phase.failed;
        _run = run;
      });
    }
    // GitHub takes a moment to list a new run and to save its gallery.
    // ponytail: Run has no id or start time, so a just-started run is told
    // from an older one by waiting up to 3 minutes for it to show as going.
    if ((run == null || run.done) && ++_waits > 18) {
      return setState(() {
        _run = run;
        _phase = run == null ? _Phase.idle : _Phase.failed;
        _error = switch (run) {
          null =>
            'GitHub has yet to start the workflow. Start it from the Actions tab of the repo.',
          Run(worked: true) =>
            'The run finished, and gallery.zip is missing from the appgallery branch. The run log shows why.',
          _ => null,
        };
      });
    }
    setState(() {
      _phase = _Phase.running;
      _run = run;
    });
    _timer = Timer(_every, () => _poll(turn, hub));
  }

  Future<void> _poll(int turn, GitHub hub) async {
    try {
      final run = await hub.lastRun();
      if (_stale(turn)) return;
      setState(() => _error = null);
      await _follow(turn, hub, run);
    } catch (e) {
      if (_stale(turn)) return;
      // A blip in a long wait: say so and keep watching.
      setState(
        () => _error = e is GitHubError
            ? e.message
            : 'GitHub sent an answer this page could not read. Still watching.',
      );
      _timer = Timer(_every, () => _poll(turn, hub));
    }
  }

  void _show(Uint8List bytes) {
    try {
      final gallery = Gallery.open(bytes);
      setState(() => _phase = _Phase.idle);
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => GalleryPage(gallery)),
        (r) => r.isFirst,
      );
    } on GalleryError catch (e) {
      setState(() {
        _phase = _Phase.idle;
        _error = e.message;
      });
    }
  }

  Future<void> _open(Future<Uint8List> file) async {
    _timer?.cancel();
    final turn = ++_turn; // only the last file chosen is opened
    setState(() {
      _opening = true;
      _fileError = null;
      _phase = _Phase.idle;
    });
    try {
      final bytes = await file;
      if (!mounted || turn != _turn) return;
      final gallery = Gallery.open(bytes);
      // A file dropped while a gallery is open takes its place.
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => GalleryPage(gallery)),
        (r) => r.isFirst,
      );
    } on GalleryError catch (e) {
      _fail(e.message);
    } on GitHubError catch (e) {
      _fail(e.message);
    } catch (_) {
      if (turn == _turn) {
        _fail('The browser could not read this file. Try choosing it again.');
      }
    } finally {
      if (mounted && turn == _turn) setState(() => _opening = false);
    }
  }

  void _sample() => _open(
    GitHub(sampleRepo, widget.send).gallery().then(
      (b) =>
          b ??
          (throw const GitHubError(
            'The sample is on its way. Try again in a few minutes.',
          )),
    ),
  );

  void _fail(String message) {
    if (!mounted) return;
    // A wrong file leaves an open gallery where it is.
    if (Navigator.of(context).canPop()) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } else {
      setState(() => _fileError = message);
    }
  }

  Widget _link(String label, Uri url) => Semantics(
    link: true,
    child: TextButton.icon(
      onPressed: () => widget.openLink(url),
      icon: const Icon(Icons.open_in_new, size: 16),
      iconAlignment: IconAlignment.end,
      label: Text(label),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 8),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      body: Stack(
        children: [
          SafeArea(
            child: LayoutBuilder(
              builder: (context, box) {
                final wide = box.maxWidth >= 880;
                final intro = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        'Walk through every screen of your app',
                        style: wide ? text.displayMedium : text.displaySmall,
                      ),
                    ),
                    const SizedBox(height: 20),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: Text(
                        'Every page, popup, sheet and notice of your Flutter app, in each state: '
                        'full, empty, loading, error, offline and signed out. On phones and tablets, '
                        'light and dark, at every text size. Step from any screen to what it opens, and back.',
                        style: text.bodyLarge,
                      ),
                    ),
                  ],
                );
                final connect = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _panel(text, wide),
                    const SizedBox(height: 20),
                    _files(text),
                  ],
                );
                final more = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _steps(text),
                    const SizedBox(height: 32),
                    _privacy(text),
                  ],
                );
                return SingleChildScrollView(
                  padding: EdgeInsets.symmetric(
                    horizontal: wide ? 56 : 20,
                    vertical: wide ? 40 : 20,
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1120),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _top(text),
                          SizedBox(height: wide ? 72 : 32),
                          if (wide)
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  flex: 5,
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      intro,
                                      const SizedBox(height: 56),
                                      more,
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 64),
                                Expanded(flex: 5, child: connect),
                              ],
                            )
                          else ...[
                            intro,
                            const SizedBox(height: 28),
                            connect,
                            const SizedBox(height: 48),
                            more,
                          ],
                          const SizedBox(height: 32),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          if (_over)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  margin: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Tones.paper.withValues(alpha: 0.86),
                    border: Border.all(color: Tones.marker, width: 3),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    'Drop to open the gallery',
                    style: text.titleLarge,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _top(TextTheme text) => SizedBox(
    width: double.infinity,
    // The link drops under the name when large text needs the room.
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (widget.goHome case final home?)
          Semantics(
            link: true,
            child: TextButton.icon(
              onPressed: home,
              icon: const Icon(Icons.arrow_back, size: 20),
              label: Text('Screenwalk', style: text.titleLarge),
              style: TextButton.styleFrom(
                foregroundColor: Tones.ink,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
            ),
          )
        else
          Text('Screenwalk', style: text.titleLarge),
        _link('Source on GitHub', Uri.https('github.com', '/$sampleRepo')),
      ],
    ),
  );

  Widget _panel(TextTheme text, bool wide) => Container(
    padding: EdgeInsets.all(wide ? 32 : 20),
    decoration: const BoxDecoration(
      color: Tones.paper,
      borderRadius: BorderRadius.all(Radius.circular(8)),
      boxShadow: [
        BoxShadow(
          color: Color(0x1F1B2123),
          offset: Offset(0, 1),
          blurRadius: 2,
        ),
        BoxShadow(
          color: Color(0x1A1B2123),
          offset: Offset(0, 12),
          blurRadius: 32,
        ),
      ],
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text('Connect GitHub', style: text.titleLarge),
        ),
        const SizedBox(height: 6),
        Text(
          'Open the gallery saved in your repo, or make its first one.',
          style: text.bodyMedium,
        ),
        const SizedBox(height: 24),
        TextField(
          controller: _repo,
          keyboardType: TextInputType.url,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            labelText: 'GitHub repo',
            hintText: 'owner/name or a github.com link',
            errorText: _repoError,
          ),
          onSubmitted: (_) => _connect(),
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _token,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          autofillHints: null, // so the browser offers no "Save password"
          decoration: const InputDecoration(
            labelText: 'Token (optional)',
            helperText:
                'For private repos and for Set up. It stays in this tab and goes only to GitHub.',
          ),
          onSubmitted: (_) => _connect(),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton(onPressed: _connect, child: const Text('Open')),
            _link('Make a token', tokenPage),
          ],
        ),
        AnimatedSize(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: _status(text),
        ),
      ],
    ),
  );

  Widget _status(TextTheme text) {
    final repo = _hub?.repo ?? '';
    final run = _run;
    final error = _error == null
        ? null
        : Semantics(
            liveRegion: true,
            child: Text(
              _error!,
              style: text.bodyMedium!.copyWith(color: Tones.alert),
            ),
          );
    Widget box(List<Widget> children) => Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 20),
      padding: const EdgeInsets.all(16),
      decoration: const BoxDecoration(
        color: Tones.sheet,
        borderRadius: BorderRadius.all(Radius.circular(6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
    Widget busy(String words) => Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Semantics(
        liveRegion: true,
        child: Row(
          children: [
            const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 12),
            Expanded(child: Text(words, style: text.bodyMedium)),
          ],
        ),
      ),
    );
    final actions = Uri.https(
      'github.com',
      '/$repo/actions/workflows/appgallery.yml',
    );

    return switch (_phase) {
      _Phase.idle when error != null => Padding(
        padding: const EdgeInsets.only(top: 20),
        child: error,
      ),
      _Phase.idle => const SizedBox(width: double.infinity),
      _Phase.looking => busy('Looking for a gallery in $repo'),
      _Phase.starting => busy('Adding the workflow to $repo and starting it'),
      _Phase.setUp => box([
        Text('Ready to make the first gallery', style: text.titleMedium),
        const SizedBox(height: 6),
        Text(
          'Set up adds one workflow file to $repo and starts it on GitHub. '
          'With a token that can write, it takes one click.',
          style: text.bodyMedium,
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton(onPressed: _setUp, child: const Text('Set up')),
            _link('Make a token', tokenPage),
          ],
        ),
      ]),
      _Phase.running => box([
        Semantics(
          liveRegion: true,
          child: Text(switch (run?.status) {
            'in_progress' => 'Taking pictures of every screen',
            'queued' ||
            'waiting' ||
            'pending' ||
            'requested' => 'Waiting for a GitHub runner',
            _ => 'Starting the run',
          }, style: text.titleMedium),
        ),
        const SizedBox(height: 12),
        const LinearProgressIndicator(semanticsLabel: 'Run in progress'),
        const SizedBox(height: 12),
        Text(
          'A run takes about 5 to 40 minutes. Keep this tab open, and the gallery opens here when it is ready.',
          style: text.bodyMedium,
        ),
        if (error != null) ...[const SizedBox(height: 8), error],
        if (run != null) ...[
          const SizedBox(height: 4),
          _link('Watch it on GitHub', Uri.parse(run.url)),
        ],
      ]),
      _Phase.failed => box([
        Semantics(
          liveRegion: true,
          child: Text(
            run?.conclusion == 'cancelled'
                ? 'The last run was cancelled.'
                : 'The last run stopped before the gallery was ready.',
            style: text.titleMedium!.copyWith(color: Tones.alert),
          ),
        ),
        if (error != null) ...[const SizedBox(height: 6), error],
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton(onPressed: _setUp, child: const Text('Try again')),
            if (run != null) _link('See the run log', Uri.parse(run.url)),
          ],
        ),
      ]),
      _Phase.copy => box([
        ?error,
        const SizedBox(height: 12),
        FutureBuilder<String>(
          future: _yaml,
          builder: (context, yaml) => switch (yaml) {
            AsyncSnapshot(hasError: true, :final error) => Text(
              error is GitHubError
                  ? error.message
                  : 'Could not read the files of this repo. Try again.',
              style: text.bodyMedium!.copyWith(color: Tones.alert),
            ),
            AsyncSnapshot(:final data?) => _workflow(text, repo, data, actions),
            _ => busy('Writing the workflow for $repo'),
          },
        ),
      ]),
    };
  }

  Widget _workflow(
    TextTheme text,
    String repo,
    String yaml,
    Uri actions,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        'Add this file to the repo as .github/workflows/appgallery.yml',
        style: text.titleMedium,
      ),
      const SizedBox(height: 8),
      Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: Tones.paper,
          border: Border.all(color: Tones.edge),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Stack(
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(14, 12, 56, 12),
              child: SelectableText(
                yaml,
                style: condensed.copyWith(color: Tones.ink, height: 1.45),
              ),
            ),
            Positioned(
              top: 2,
              right: 2,
              child: IconButton(
                tooltip: 'Copy workflow',
                icon: const Icon(Icons.copy),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: yaml));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Workflow copied')),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 4,
        children: [
          _link(
            'Create the file on GitHub',
            Uri.parse(
              'https://github.com/$repo/new/${_hub?.branch ?? 'main'}?filename=.github/workflows/appgallery.yml',
            ),
          ),
          _link('Open the Actions tab', actions),
        ],
      ),
      const SizedBox(height: 4),
      Text(
        'Then start the run from the Actions tab, and press Continue to watch it here.',
        style: text.bodyMedium,
      ),
      const SizedBox(height: 12),
      FilledButton(onPressed: _connect, child: const Text('Continue')),
    ],
  );

  Widget _files(TextTheme text) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          OutlinedButton(
            onPressed: _opening ? null : _sample,
            child: Text(_opening ? 'Opening' : 'Try a sample'),
          ),
          TextButton(
            onPressed: _opening ? null : () => widget.chooseFile(_open),
            child: const Text('Choose gallery.zip'),
          ),
        ],
      ),
      const SizedBox(height: 6),
      Text(
        'You can also drop a gallery.zip anywhere on this page.',
        style: text.bodyMedium,
      ),
      if (_fileError case final e?) ...[
        const SizedBox(height: 8),
        Semantics(
          liveRegion: true,
          child: Text(e, style: text.bodyMedium!.copyWith(color: Tones.alert)),
        ),
      ],
    ],
  );

  Widget _steps(TextTheme text) {
    Widget step(String n, String title, String body) => Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 36,
            child: Text(
              n,
              style: condensed.copyWith(
                fontSize: 28,
                height: 1,
                color: Tones.marker,
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: text.titleMedium),
                const SizedBox(height: 4),
                Text(body, style: text.bodyMedium),
              ],
            ),
          ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text('How it works', style: text.titleLarge),
        ),
        step(
          '1',
          'Connect your repo',
          'Type its name here. A private repo also needs a token.',
        ),
        step(
          '2',
          'Your Action takes the pictures',
          'A GitHub Action runs in your own repo, on GitHub’s runner, and saves gallery.zip on the appgallery branch.',
        ),
        step(
          '3',
          'Walk every screen',
          'Flick through each screen in every state, size, theme and text size, and follow where each one leads.',
        ),
      ],
    );
  }

  Widget _privacy(TextTheme text) => Container(
    padding: const EdgeInsets.only(top: 20),
    decoration: const BoxDecoration(
      border: Border(top: BorderSide(color: Tones.edge)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 2, right: 12),
          child: Icon(Icons.lock_outline, size: 18, color: Tones.soft),
        ),
        Expanded(
          child: Text(
            'This page is plain files with one connection: your browser to api.github.com. '
            'Your token lives only in this tab’s memory, and your pictures come straight from GitHub to you.',
            style: text.bodyMedium,
          ),
        ),
      ],
    ),
  );
}
