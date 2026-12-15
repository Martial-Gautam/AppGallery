// Boots an app's real main() headless with the outside world faked. Supabase
// is the first backend adapter.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'phone.dart';
import 'world.dart';

enum Mode { signedOut, empty, full, error, offline, loading }

// ── Plugins: answer every channel, remember which were asked ──────────────
class GalleryBinding extends AutomatedTestWidgetsFlutterBinding {
  static final asked = <String>{};
  @override
  TestDefaultBinaryMessenger createBinaryMessenger() =>
      TestDefaultBinaryMessenger(_CatchAll(super.createBinaryMessenger()));
}

class _CatchAll implements BinaryMessenger {
  _CatchAll(this.inner);
  final BinaryMessenger inner;

  @override
  Future<ByteData?> send(String channel, ByteData? message) async {
    final reply = await inner.send(channel, message);
    if (reply != null) return reply;
    GalleryBinding.asked.add(channel);
    if (channel.startsWith('dev.flutter.pigeon.')) {
      return const StandardMessageCodec().encodeMessage(<Object?>[null]);
    }
    for (final codec in const <MethodCodec>[StandardMethodCodec(), JSONMethodCodec()]) {
      try {
        codec.decodeMethodCall(message);
        return codec.encodeSuccessEnvelope(
          channel.endsWith('/path_provider') ? Directory.systemTemp.createTempSync('gallery').path : null,
        );
      } catch (_) {}
    }
    return null;
  }

  @override
  void setMessageHandler(String channel, MessageHandler? handler) =>
      inner.setMessageHandler(channel, handler);
  @override
  // ignore: deprecated_member_use
  Future<void> handlePlatformMessage(String c, ByteData? d, PlatformMessageResponseCallback? cb) =>
      // ignore: deprecated_member_use
      inner.handlePlatformMessage(c, d, cb);
}

// ── Network: every request is answered here, none reaches the internet ────
class FakeNet extends HttpOverrides {
  FakeNet(this.mode, this.world);
  Mode mode;
  final World world;
  final log = <String>[];
  final _seen = <String, int>{};

  @override
  HttpClient createHttpClient(SecurityContext? context) => _Client(this);

  /// Null means "never answers".
  _Response? answer(String method, Uri uri, HttpHeaders headers, [String body = '']) {
    final p = uri.path, q = uri.queryParameters;
    log.add('$method $p?${Uri.decodeQueryComponent(uri.query)}');
    if (p.startsWith('/auth/v1/user')) return _json(200, world.user);
    if (p.startsWith('/auth/v1/token')) return _json(200, world.session);
    if (p.startsWith('/auth/v1')) return _json(200, {});
    if (p.startsWith('/realtime/') && headers.value('sec-websocket-key') != null) {
      if (mode != Mode.full && mode != Mode.empty) throw const SocketException('Failed host lookup');
      return _live(headers.value('sec-websocket-key')!);
    }
    if (mode == Mode.loading) return null;
    if (mode == Mode.error) return _json(500, {'message': 'Server error', 'code': '500'});
    final again = _seen.update('$method $uri', (n) => n + 1, ifAbsent: () => 1);
    final full = mode == Mode.full && again <= 20;
    if (p.startsWith('/storage/v1/object/sign')) {
      // Many files at once (bucket only, a list of paths) or one.
      if (p.split('/').length == 6 && body.contains('"paths"')) {
        return _json(200, [
          for (final f in (jsonDecode(body) as Map)['paths'] as List)
            {'path': f, 'signedURL': '/object/sign/sample.png?token=x', 'error': null},
        ]);
      }
      return _json(200, {'signedURL': '/object/sign/sample.png?token=x'});
    }
    if (p.startsWith('/storage/v1/') || p.contains(RegExp(r'\.(png|jpe?g|webp)$'))) {
      return _Response(200, _png, 'image/png');
    }
    if (p.startsWith('/rest/v1/rpc/')) {
      return _json(200, world.rpc(p.split('/').last, full: full));
    }
    if (p.startsWith('/rest/v1/')) {
      final one = (headers.value('accept') ?? '').contains('vnd.pgrst.object');
      final table = p.split('/').last;
      if (method != 'GET') {
        // Asked to send back what was saved: a row with the new values in it.
        if (!(headers.value('prefer') ?? '').contains('return=representation')) return _json(201, one ? {} : []);
        final sent = body.isEmpty ? const {} : jsonDecode(body);
        final row = world.query(table, method == 'POST' ? const {} : q).firstOrNull;
        final saved = [for (final s in sent is List ? sent : [sent]) {...?row, ...(s as Map).cast<String, dynamic>()}];
        return _json(201, one ? saved.firstOrNull ?? {} : saved);
      }
      // Empty still has the signed-in person's own profile row.
      final self = table == world.schema.account || q['id'] == 'eq.$me';
      final rows = full
          ? world.query(table, q)
          : self ? world.query(table, q, onlyMine: true) : <Row>[];
      if (!one) return _json(200, rows);
      return rows.isEmpty
          ? _json(406, {'code': 'PGRST116', 'message': 'no rows', 'details': '0 rows'})
          : _json(200, rows.first);
    }
    return _json(200, {});
  }
}

/// Anything that skips HTTP and opens a connection of its own finds none.
base class NoSockets extends IOOverrides {
  @override
  Future<Socket> socketConnect(host, int port, {sourceAddress, int sourcePort = 0, Duration? timeout}) =>
      throw const SocketException('Failed host lookup');
  @override
  Future<ConnectionTask<Socket>> socketStartConnect(host, int port, {sourceAddress, int sourcePort = 0}) =>
      throw const SocketException('Failed host lookup');
}

class _Client implements HttpClient {
  _Client(this.net);
  final FakeNet net;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    if (net.mode == Mode.offline && !url.path.startsWith('/auth/v1')) {
      net.log.add('$method ${url.path} (offline)');
      throw const SocketException('Failed host lookup');
    }
    return _Request(net, method, url);
  }
  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);
  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);
  @override
  void close({bool force = false}) {}
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _Request implements HttpClientRequest {
  _Request(this.net, this.method, this.uri);
  final FakeNet net;
  @override
  final String method;
  @override
  final Uri uri;
  @override
  final HttpHeaders headers = _Headers();
  final _body = BytesBuilder();
  final _done = Completer<HttpClientResponse>();
  @override
  void add(List<int> data) => _body.add(data);
  @override
  Future addStream(Stream<List<int>> s) => s.forEach(_body.add);
  @override
  void write(Object? o) {}
  @override
  Future<HttpClientResponse> close() {
    final r = net.answer(method, uri, headers, utf8.decode(_body.takeBytes(), allowMalformed: true));
    if (r != null && !_done.isCompleted) _done.complete(r);
    return _done.future;
  }
  @override
  Future<HttpClientResponse> get done => _done.future;
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _Headers implements HttpHeaders {
  final map = <String, List<String>>{};
  @override
  void set(String n, Object v, {bool preserveHeaderCase = false}) => map[n.toLowerCase()] = ['$v'];
  @override
  void add(String n, Object v, {bool preserveHeaderCase = false}) => (map[n.toLowerCase()] ??= []).add('$v');
  @override
  String? value(String n) => map[n.toLowerCase()]?.join(',');
  @override
  List<String>? operator [](String n) => map[n.toLowerCase()];
  @override
  void forEach(void Function(String, List<String>) f) => map.forEach(f);
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this.statusCode, this.bytes, String type) {
    headers.set('content-type', type);
  }
  @override
  final int statusCode;
  final List<int> bytes;
  Socket? wire;
  @override
  Future<Socket> detachSocket() async => wire!;
  @override
  final HttpHeaders headers = _Headers();
  @override
  int get contentLength => bytes.length;
  @override
  String get reasonPhrase => statusCode < 400 ? 'OK' : 'Error';
  @override
  bool get isRedirect => false;
  @override
  bool get persistentConnection => false;
  @override
  List<RedirectInfo> get redirects => const [];
  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;
  @override
  StreamSubscription<List<int>> listen(void Function(List<int>)? onData,
          {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      Stream.value(bytes).listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

// ── Supabase's live connection: accepts every channel, then stays quiet ───
_Response _live(String key) {
  final app = StreamController<Uint8List>(), server = StreamController<Uint8List>();
  final socket = WebSocket.fromUpgradedSocket(_Wire(server.stream, app), serverSide: true);
  socket.listen((m) {
    // Either [join, ref, topic, event, payload] or an object with those names.
    final d = m is String ? jsonDecode(m) : null;
    final (join, ref, topic, event, payload) = switch (d) {
      [final j, final r, final t, final e, final p] => (j, r, t, e, p),
      {'topic': final t, 'event': final e} => (d['join_ref'], d['ref'], t, e, d['payload']),
      _ => (null, null, null, null, null),
    };
    if (topic == null) return;
    final List wanted = switch (payload) {
      {'config': {'postgres_changes': final List l}} => l,
      _ => const [],
    };
    final reply = {'status': 'ok', 'response': {if (event == 'phx_join') 'postgres_changes': [for (final (i, w) in wanted.indexed) {...w as Map, 'id': i + 1}]}};
    socket.add(jsonEncode(d is List
        ? [join, ref, topic, 'phx_reply', reply]
        : {'join_ref': join, 'ref': ref, 'topic': topic, 'event': 'phx_reply', 'payload': reply}));
  }, onError: (_) {});
  return _Response(101, const [], 'text/plain')
    ..wire = _Wire(app.stream, server)
    ..headers.set('connection', 'Upgrade')
    ..headers.set('upgrade', 'websocket')
    ..headers.set('sec-websocket-accept', accept(key));
}

/// One end of a connection that never leaves this process.
class _Wire extends Stream<Uint8List> implements Socket {
  _Wire(this._in, this._out);
  final Stream<Uint8List> _in;
  final StreamController<Uint8List> _out;
  final _done = Completer<void>();
  @override
  StreamSubscription<Uint8List> listen(void Function(Uint8List)? onData, {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      _in.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  @override
  void add(List<int> data) => _out.isClosed ? null : _out.add(Uint8List.fromList(data));
  @override
  Future<void> addStream(Stream<List<int>> s) => s.forEach(add);
  @override
  Future<void> flush() async {}
  @override
  Future<void> close() async => destroy();
  @override
  void destroy() {
    if (!_out.isClosed) _out.close();
    if (!_done.isCompleted) _done.complete();
  }
  @override
  Future<void> get done => _done.future;
  @override
  bool setOption(SocketOption option, bool enabled) => true;
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

_Response _json(int code, Object? body) =>
    _Response(code, utf8.encode(jsonEncode(body)), 'application/json; charset=utf-8');

final Uint8List _png = File('test/_appgallery/sample.png').readAsBytesSync();

// ── A signed-in person nobody has to be ───────────────────────────────────
final _exp = DateTime(2099).millisecondsSinceEpoch ~/ 1000;
String _b64(Object o) => base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
extension Account on World {
  Map get _who => saved['_account'] as Map? ?? const {};
  Map<String, Object?> get user => {
    'id': me, 'aud': 'authenticated', 'role': 'authenticated',
    'email': _who['email'] ?? 'alex@example.com', 'phone': '',
    'app_metadata': {'provider': 'email'},
    'user_metadata': {'full_name': _who['name'] ?? 'Alex Morgan'},
    'created_at': '2026-01-01T00:00:00Z',
  };
  Map<String, Object?> get session => {
    'access_token': '${_b64({'alg': 'HS256', 'typ': 'JWT'})}.${_b64({'sub': me, 'exp': _exp, 'role': 'authenticated', 'aud': 'authenticated'})}.c3Bpa2U',
    'token_type': 'bearer', 'expires_in': 3600, 'expires_at': _exp,
    'refresh_token': 'sample', 'user': user,
  };
}

// ── Fonts: the app's own, plus Roboto for text that names none ────────────
Future<void> loadFonts(List<String> roboto) async {
  final manifest = jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final f in manifest.cast<Map<String, dynamic>>()) {
    final loader = FontLoader(f['family'] as String);
    for (final a in (f['fonts'] as List).cast<Map<String, dynamic>>()) {
      loader.addFont(rootBundle.load(a['asset'] as String));
    }
    await loader.load();
  }
  for (final family in ['Roboto', 'FlutterTest', 'Ahem']) {
    final loader = FontLoader(family);
    for (final p in roboto) {
      loader.addFont(Future.value(File(p).readAsBytesSync().buffer.asByteData()));
    }
    await loader.load();
  }
}
