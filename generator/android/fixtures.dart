import 'dart:convert';
import 'dart:io';

import '../schema.dart';
import '../world.dart';

Future<HttpServer> serve(
  World world, {
  required bool full,
  required void Function() onRead,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    final response = request.response;
    response.headers.contentType = ContentType.json;
    try {
      final path = request.uri.pathSegments;
      if (request.method != 'GET') {
        response.statusCode = 405;
      } else if (path.length != 3 ||
          path[0] != 'rest' ||
          path[1] != 'v1' ||
          !(world.schema.tables.containsKey(path.last) ||
              (world.saved[path.last] is List &&
                  !path.last.startsWith('rpc:')))) {
        response.statusCode = 404;
      } else {
        final (code, body) = world.read(
          path.last,
          request.uri.queryParameters,
          full: full,
          single:
              request.headers.value('accept')?.contains('vnd.pgrst.object') ??
              false,
        );
        response.statusCode = code;
        response.write(jsonEncode(body));
        onRead();
      }
    } catch (_) {
      response.statusCode = 400;
    } finally {
      await response.close();
    }
  });
  return server;
}

// Run inside the same private network namespace as both isolated test JVMs.
Future<void> main(List<String> args) async {
  final root = args.first;
  final out = Platform.environment['OUT']!;
  final migrations = Directory('$root/supabase/migrations');
  final world = World.capture(
    Schema.load(migrations.existsSync() ? migrations.path : null),
    '$root/screenwalk-fixtures.json',
  );
  final preview = Platform.environment['CAPTURE_MODE'] == 'preview';
  for (final state in ['full', if (!preview) 'empty']) {
    var reads = 0;
    final server = await serve(
      world,
      full: state == 'full',
      onRead: () => reads++,
    );
    try {
      final child = await Process.start(
        args[1],
        args.sublist(2),
        mode: ProcessStartMode.inheritStdio,
        environment: {
          'SCREENWALK_SUPABASE_URL': 'http://127.0.0.1:${server.port}',
          'SCREENWALK_STATE': state,
        },
      );
      final result = await child.exitCode;
      if (result != 0) {
        exitCode = result;
        return;
      }
    } finally {
      await server.close(force: true);
    }
    if (reads == 0) {
      throw StateError(
        'No fixture reads in $state. Configure the app to use SCREENWALK_SUPABASE_URL.',
      );
    }
    File('$out/$state.reads').writeAsStringSync('$reads');
  }
}
