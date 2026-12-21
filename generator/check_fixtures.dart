import 'dart:convert';
import 'dart:io';

import 'android/fixtures.dart' as fixtures;
import 'schema.dart';
import 'world.dart';

void check(bool ok, String message) {
  if (!ok) throw StateError(message);
}

Future<void> main() async {
  final root = File.fromUri(Platform.script).parent.path;
  final app = '$root/android/fixture';
  World load() => World.capture(
    Schema.load('$app/supabase/migrations'),
    '$app/screenwalk-fixtures.json',
  );
  final world = load();
  const fields = {'select': '*,authors(name)'};
  final books = world.query('books', fields);
  check(world.query('books', {'id': 'eq.missing'}).isEmpty, 'unknown ID');
  final linked = world.query('authors', {'select': 'books(id)'}).single;
  check((linked['books'] as List).length == 3, 'reverse relation');
  check(
    books.length == 3 && books.map((r) => r['id']).toSet().length == 3,
    'unique records',
  );
  check(
    books.every(
      (r) =>
          r['author_id'] == 'writer-42' &&
          (r['authors'] as Map)['name'] == 'Ada',
    ),
    'related override',
  );
  check(
    jsonEncode(books) == jsonEncode(load().query('books', fields)),
    'repeatability',
  );
  for (final full in [true, false]) {
    var count = 0;
    final server = await fixtures.serve(
      world,
      full: full,
      onRead: () => count++,
    );
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    try {
      check(server.address.address == '127.0.0.1', 'loopback only');
      Future<void> request(
        String table,
        Map<String, String> q, {
        bool single = false,
        int? reject,
      }) async {
        final uri = Uri.http('127.0.0.1:${server.port}', '/rest/v1/$table', q);
        final req = await client.openUrl(reject == 405 ? 'POST' : 'GET', uri);
        if (single) {
          req.headers.set('Accept', 'application/vnd.pgrst.object+json');
        }
        final response = await req.close();
        final body = await utf8.decoder.bind(response).join();
        if (reject != null) {
          check(response.statusCode == reject, 'unsupported request');
          return;
        }
        final (code, expected) = world.read(
          table,
          q,
          full: full,
          single: single,
        );
        check(
          response.statusCode == code && body == jsonEncode(expected),
          'adapter parity',
        );
        if (single) check(code == (full ? 200 : 406), 'single row');
        if (!full && !single) check(body == '[]', 'empty');
      }

      await request('books', fields);
      await request('authors', {'id': 'eq.writer-42'}, single: true);
      await request('authors', {'id': 'eq.missing'});
      await request('unknown', {}, reject: 404);
      await request('books', {}, reject: 405);
      check(count == 3, 'only count supported requests');
    } finally {
      client.close(force: true);
      await server.close(force: true);
    }
  }
  stdout.writeln('Supabase fixture checks passed');
}
