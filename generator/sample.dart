// Sample values for opening a popup or screen straight from the app's code.
// openers.dart, written by openers.py, says what each one needs.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';

import 'world.dart';

class Opener {
  const Opener(this.site, this.title, {this.widget = '', this.route, this.show, this.isIt, this.call, this.syntheticEvent = false});
  final bool syntheticEvent;

  /// The line of the app that opens it, and what it is called.
  final String site, title;

  /// The page it belongs to, or how to make the widget it belongs to.
  final String widget;
  final String? route;
  final Widget Function(BuildContext context)? show;

  /// The code to call, and whose code it is.
  final bool Function(Object state)? isIt;
  final void Function(Object? state, BuildContext context)? call;
}

final sample = Sample();

class Sample {
  late World world;

  static String _snake(String s) => s.replaceAllMapped(RegExp('(?<=[a-z0-9])[A-Z]'), (m) => '_${m[0]}').toLowerCase();

  /// The second row where there is one: someone other than the account.
  Map<String, dynamic>? _row(String words) {
    // "notification_item" is a row of notifications: the longest part that fits.
    final parts = words.split('_');
    final names = [
      for (var n = parts.length; n > 0; n--)
        for (var i = 0; i + n <= parts.length; i++) parts.sublist(i, i + n).join('_'),
    ];
    for (final name in names) {
      final table = world.schema.tables.keys.where((t) => one(t) == name).firstOrNull;
      if (table == null) continue;
      final rows = world.query(table, const {});
      if (rows.isNotEmpty) return jsonDecode(jsonEncode(rows[rows.length > 1 ? 1 : 0])) as Map<String, dynamic>;
    }
    return null;
  }

  Map<String, dynamic> row(String type) => _row(_snake(type)) ?? {};

  /// The first of two ways to make something that works.
  T either<T>(T Function() a, T Function() b) {
    try {
      return a();
    } catch (_) {
      return b();
    }
  }

  DateTime now() {
    final fixed = Platform.environment['CAPTURE_TIME'] ?? '';
    return fixed.isEmpty ? DateTime.now() : DateTime.parse(fixed).toLocal();
  }

  String text(String name) {
    final words = _snake(name);
    if (words == 'id' || words.endsWith('_id')) return '${_row(words.replaceFirst(RegExp('_?id\$'), ''))?['id'] ?? fakeId(2)}';
    if (words.contains('initial')) return 'PN';
    if (RegExp('date|_at\$|^at\$|day').hasMatch(words)) return now().toIso8601String();
    return '${world.value('', words, 1, type: 'text') ?? 'Sample'}';
  }

  int number(String name) => name.toLowerCase().contains('index') ? 0 : 3;

  final picture = File('test/_appgallery/sample.png').readAsBytesSync();
}
