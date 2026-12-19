import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'github.dart';

/// [Send] through the browser's fetch.
Future<Reply> browserSend(String method, Uri url, Map<String, String> headers, String? body) async {
  final r = await web.window
      .fetch(
        url.toString().toJS,
        web.RequestInit(
          method: method,
          headers: headers.jsify()! as web.HeadersInit,
          body: body?.toJS,
          cache: 'no-store', // a finished run must show its new gallery
        ),
      )
      .toDart;
  return (status: r.status, body: (await r.arrayBuffer().toDart).toDart.asUint8List());
}
