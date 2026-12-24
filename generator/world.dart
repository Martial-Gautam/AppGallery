// The fake backend's data: a small PostgREST over rows that come from a saved
// fixture file when there is one, or are built from the schema when not.
import 'dart:convert';
import 'dart:io';

import 'schema.dart';

const me = 'aaaaaaaa-0000-4000-8000-000000000001';
String fakeId(int n) => 'aaaaaaaa-0000-4000-8000-${n.toString().padLeft(12, '0')}';

const _reserved = {'select', 'order', 'limit', 'offset', 'on_conflict', 'columns', 'or', 'and'};
const _mine = {'user_id', 'owner_id', 'author_id', 'created_by', 'sender_id', 'host_id', 'target_user_id'};
const _names = ['Alex Morgan', 'Priya Nair', 'Kenji Sato', 'Maria Silva'];

typedef Row = Map<String, Object?>;

class World {
  factory World.capture(Schema schema, String? fixtures, [String? role]) {
    final explicit = fixtures?.endsWith('/screenwalk-fixtures.json') ?? false;
    final world = World(schema, fixtures, role, explicit ? DateTime.utc(2025, 1, 15, 12) : null);
    if (explicit) {
      for (final entry in world.saved.entries) {
        if (entry.key == '_params' || entry.key.startsWith('rpc:')) continue;
        final rows = entry.value;
        if (rows is! List || rows.any((r) => r is! Map)) {
          throw const FormatException('Expected a list of records for each fixture table');
        }
      }
      // Freeze the generated rows before filtering. A lookup for an unknown
      // ID must not manufacture a new record or change an existing relation.
      final generated = {
        for (final table in schema.tables.keys)
          if (!world.saved.containsKey(table)) table: world.query(table, const {}),
      };
      world.saved.addAll(generated);
    }
    return world;
  }

  World(this.schema, [String? fixtures, this.role, this.clock])
      : saved = fixtures == null || !File(fixtures).existsSync()
            ? const {}
            : (jsonDecode(File(fixtures).readAsStringSync()) as Map)['rows'] as Map<String, dynamic>;
  final Schema schema;
  final DateTime? clock;
  DateTime get _now {
    final fixed = Platform.environment['CAPTURE_TIME'] ?? '';
    return fixed.isEmpty ? clock ?? DateTime.now() : DateTime.parse(fixed);
  }
  final Map<String, dynamic> saved;

  /// What the account's "role" is, for a page that only some may open.
  final String? role;

  /// Supabase table reads shared by Flutter's HTTP override and Android loopback.
  (int, Object) read(String table, Map<String, String> q, {required bool full, bool single = false}) {
    final self = table == schema.account || q['id'] == 'eq.$me';
    final rows = full ? query(table, q) : self ? query(table, q, onlyMine: true) : <Row>[];
    if (!single) return (200, rows);
    return rows.isEmpty
        ? (406, {'code': 'PGRST116', 'message': 'no rows', 'details': '0 rows'})
        : (200, rows.first);
  }

  List<Row> query(String table, Map<String, String> q, {int n = 3, bool onlyMine = false}) {
    final cols = splitTop(q['select'] ?? '*').map((c) => c.trim()).toList();
    final limit = int.tryParse(q['limit'] ?? '') ?? 1000;
    final filters = {
      for (final e in q.entries)
        if (!_reserved.contains(e.key) && !e.key.contains('.')) e.key: e.value,
    };
    final key = schema.keys[table] ?? 'id';
    final rows = saved[table] as List?;
    if (rows != null) {
      return [
        for (final (i, r) in rows.indexed)
          if ((!onlyMine || (r as Map)[key] == me) && filters.entries.every((f) => _passes((r as Map)[f.key], f.value)))
            _project(table, cols, Row.from(r as Map), i, written: true),
      ].take(limit).toList();
    }
    final one = filters['id']?.startsWith('eq.') ?? false;
    return [
      for (var i = 0; i < (one || onlyMine ? 1 : n); i++)
        _project(table, cols, {
          for (final c in (schema.tables[table] ?? const {'id': 'uuid'}).keys)
            c: value(table, c, i),
          for (final f in filters.entries)
            if (_literal(f.value, i) case (final v,)) f.key: v,
        }, i),
    ].where((r) => !onlyMine || (r[key] ?? me) == me).take(limit).toList();
  }

  /// The address to open for a route: a saved one, or its first row's id.
  String address(String route) {
    final given = (saved['_params'] as Map?)?[route];
    if (given is String && given.startsWith('/')) return given;
    final parts = route.split('/');
    for (final (i, p) in parts.indexed) {
      if (!p.startsWith(':')) continue;
      final said = i == 0 ? '' : parts[i - 1].replaceAll('-', '_');
      final table = schema.tables.keys.where((t) => t == said || one(t) == said).firstOrNull ?? said;
      final key = schema.keys[table] ?? 'id';
      final first = query(table, const {}).firstOrNull;
      parts[i] = '${first == null ? fakeId(2) : first[key]}';
    }
    return parts.join('/');
  }

  Object? rpc(String name, {required bool full}) {
    if (full && saved.containsKey('rpc:$name')) return saved['rpc:$name'];
    // A function that changes data says "nothing to do", so the app settles.
    final answers = full && schema.reads.contains(name);
    final (kind, what) = schema.functions[name] ?? ('setof', '');
    switch (kind) {
      case 'setof' when schema.tables.containsKey(what):
        return answers ? query(what as String, const {}) : <Row>[];
      case 'table':
        final cols = what as Map<String, String>;
        return [
          if (answers)
            for (var i = 0; i < 3; i++)
              {for (final c in cols.keys) c: value('', c, i, type: cols[c])},
        ];
      case 'scalar':
        final t = '$what';
        if (schema.tables.containsKey(t)) return answers ? query(t, const {}).firstOrNull : null;
        if (t.startsWith('bool')) return answers;
        if (t.startsWith(RegExp('int|bigint|smallint|numeric'))) return answers ? 3 : 0;
        if (t == 'text') return answers ? 'Sample' : '';
        if (t == 'uuid') return fakeId(2);
        if (t.startsWith('json')) return <String, Object?>{};
        return null;
    }
    return <Row>[];
  }

  /// The asked-for columns of a row. In a [written] row, text and links that
  /// were left out were left out on purpose.
  Row _project(String table, List<String> cols, Row r, int i, {bool written = false}) {
    Object? get(String c) {
      if (role != null && c == 'role' && table == schema.account && r[schema.keys[table] ?? 'id'] == me) return role;
      if (r.containsKey(c)) return r[c];
      final t = schema.tables[table]?[c] ?? '';
      final optional = written && !(schema.required[table]?.contains(c) ?? false);
      return optional && (t.startsWith('uuid') || t.startsWith('text')) ? null : value(table, c, i);
    }

    final known = schema.tables[table] ?? const <String, String>{};
    final out = Row();
    for (final raw in cols) {
      if (raw == '*') {
        for (final c in {...known.keys, ...r.keys}) {
          out[c] = get(c);
        }
        continue;
      }
      final embed = RegExp(r'^(?:(\w+):)?(\w+)(?:!\w+)*\(([\s\S]*)\)$').firstMatch(raw);
      if (embed != null) {
        final rel = embed.group(2)!;
        // The child's column that points here, or ours that points at it.
        String? link(String from, String to) =>
            schema.refs.entries.where((e) => e.key.startsWith('$from.') && e.value == to).firstOrNull?.key.split('.').last ??
            ((schema.tables[from]?.containsKey('${one(to)}_id') ?? false) ? '${one(to)}_id' : null);
        final theirs = link(rel, table), ours = link(table, rel);
        final many = theirs != null;
        final child = query(rel, {
          'select': embed.group(3)!,
          if (many) theirs: 'eq.${r[schema.keys[table] ?? 'id']}',
          if (!many && r[ours] != null) schema.keys[rel] ?? 'id': 'eq.${r[ours]}',
        });
        out[embed.group(1) ?? rel] = many ? child : child.firstOrNull;
        continue;
      }
      final parts = raw.split('::').first.replaceAll('"', '').split(':');
      final c = parts.last.split('->').first;
      out[parts.first] = get(c);
    }
    return out;
  }

  Object? value(String table, String c, int i, {String? type}) {
    final t = type ?? schema.tables[table]?[c] ?? '';
    final must = type != null || (schema.required[table]?.contains(c) ?? false);
    final allowed = schema.allowed['$table.$c'];
    if (allowed != null && allowed.isNotEmpty) {
      // The account sees everything it can, so no page turns it away.
      final top = table == schema.account && i == 0 ? allowed.where((v) => RegExp('admin|owner').hasMatch(v)) : const <String>[];
      if (top.isNotEmpty) return top.first;
      final good = allowed.where((v) => !RegExp(
          'cancel|reject|declin|delet|remov|block|expire|archiv|fail|ended|missed').hasMatch(v)).toList();
      return (good.isEmpty ? allowed : good)[i % (good.isEmpty ? allowed : good).length];
    }
    if (t.endsWith('[]')) return <Object?>[];
    final target = schema.refs['$table.$c'];
    if (clock != null && target != null && target != table) {
      final parents = saved[target] as List?;
      final key = schema.keys[target] ?? 'id';
      if (parents != null) return parents.isEmpty ? null : parents[i % parents.length][key];
      if (schema.tables[target]?.containsKey(key) == true && !schema.refs.containsKey('$target.$key')) {
        return value(target, key, i);
      }
    }
    if (c == schema.keys[table] && table == schema.account || schema.isPerson(table, c) && (must || i == 0)) {
      return i == 0 ? me : fakeId(i + 1);
    }
    if (target != null && target != table && !(schema.tables[target]?[schema.keys[target]] ?? 'uuid').startsWith('uuid')) {
      return value(target, schema.keys[target]!, i);
    }
    if (c == schema.keys[table] && t == 'text') return '${one(table)}-${i + 1}';
    if (t.startsWith('json')) {
      return schema.jsonLists.contains('$table.$c') ? <Object?>[] : <String, Object?>{};
    }
    if (t == 'uuid' || (t.isEmpty && (c == 'id' || c.endsWith('_id')))) {
      if (c == 'id' || c == schema.keys[table]) {
        // Ids never repeat across tables. Where others may link here by
        // guesswork, the plain ones stay, so those links still hold.
        final linked = schema.refs.containsValue(table) || schema.tables.values.any((t) => t.containsKey('${one(table)}_id'));
        final own = table.codeUnits.fold(7, (h, u) => h * 31 + u & 0xffff).toRadixString(16).padLeft(4, '0');
        return linked || table.isEmpty || !schema.tables.containsKey(table) ? fakeId(i + 2) : fakeId(i + 2).replaceFirst('0000', own);
      }
      if (_mine.contains(c)) return i == 0 ? me : fakeId(i + 1);
      // Chains only: a link points at the row before, so nothing loops.
      return i == 0 && !must ? null : fakeId(i == 0 ? 2 : i + 1);
    }
    if (t.startsWith('bool') || (t.isEmpty && RegExp('^(is|has|can)_').hasMatch(c))) {
      return RegExp('completed|verified|active|enabled|accepted|approved').hasMatch(c);
    }
    if (t.startsWith('timestamp') || (t.isEmpty && c.endsWith('_at'))) {
      final plain = RegExp('^(created|updated|starts|start|sent|taken|last|joined|posted)').hasMatch(c);
      if (!plain && !must) return null; // deleted_at, cancelled_at, ended_at…
      final days = c.startsWith('start') ? 2 + i : -i;
      return _now.toUtc().add(Duration(days: days, hours: -1)).toIso8601String();
    }
    if (t == 'date') {
      if (c.contains('birth')) return '${1960 + i * 14}-0${i + 1}-15';
      final ahead = RegExp('start|end|due|event|until|expir').hasMatch(c);
      return '${_now.add(Duration(days: ahead ? 4 + i : -30 * (i + 1)))}'.split(' ').first;
    }
    if (t.startsWith('time')) return '10:00:00';
    if (RegExp('^(int|bigint|smallint|serial)').hasMatch(t)) return 3 + i;
    if (RegExp('^(numeric|real|double|float|decimal)').hasMatch(t)) {
      return c.startsWith('lat') ? 26.9 : RegExp('^(lng|lon)').hasMatch(c) ? 75.8 : 1.5;
    }
    if (RegExp('url|path|photo|image|avatar|thumb|cover').hasMatch(c)) return c.contains('url') ? 'https://sample.invalid/$i.png' : 'sample/$i.png';
    if (c == 'first_name') return _names[i % 4].split(' ').first;
    if (c == 'last_name') return _names[i % 4].split(' ').last;
    if (c == 'gender') return i.isEven ? 'male' : 'female';
    if (c.contains('name')) {
      final someone = table.isEmpty || table == schema.account || RegExp('^(full|user|display)_?name').hasMatch(c) && !schema.refs.containsValue(table) ||
          RegExp('people|person|user|member|profile|patient|contact|customer|author|staff|employee').hasMatch(table);
      return someone ? _names[i % 4] : '${one(table)[0].toUpperCase()}${one(table).substring(1).replaceAll('_', ' ')} ${i + 1}';
    }
    if (c.contains('phone')) return '+1555010$i$i';
    if (c.contains('email')) return 'person$i@example.com';
    if (RegExp('title|subject').hasMatch(c)) return ['Weekend plans', 'Team lunch', 'New photos'][i % 3];
    if (RegExp('body|content|text|message|caption|note|description|bio').hasMatch(c)) return 'Sample message ${i + 1} for the gallery.';
    return must ? 'Sample ${c.replaceAll('_', ' ')}' : null;
  }
}

String one(String t) => t.endsWith('ies')
    ? '${t.substring(0, t.length - 3)}y'
    : t == 'people' ? 'person' : t.endsWith('s') ? t.substring(0, t.length - 1) : t;

Object? _parse(String v) => switch (v) {
  'true' => true, 'false' => false, 'null' => null, _ => int.tryParse(v) ?? v,
};
List<String> _list(String v) => v.substring(v.indexOf('(') + 1, v.lastIndexOf(')'))
    .split(',').map((x) => x.trim().replaceAll('"', '')).toList();

(Object?,)? _literal(String f, int i) {
  if (f.startsWith('eq.')) return (_parse(f.substring(3)),);
  if (f.startsWith('is.')) return (_parse(f.substring(3)),);
  if (f.startsWith('in.(')) return (_list(f)[i % _list(f).length],);
  return null;
}

bool _passes(Object? v, String f) {
  final dot = f.indexOf('.');
  if (dot < 0) return true;
  final op = f.substring(0, dot), arg = f.substring(dot + 1);
  int cmp() => '$v'.compareTo(arg);
  return switch (op) {
    'not' => !_passes(v, arg),
    'eq' => '$v' == arg,
    'neq' => '$v' != arg,
    'is' => v == _parse(arg),
    'in' => _list(arg).contains('$v'),
    'gt' => v != null && cmp() > 0,
    'gte' => v != null && cmp() >= 0,
    'lt' => v != null && cmp() < 0,
    'lte' => v != null && cmp() <= 0,
    _ => true,
  };
}

/// Self-check: dart generator/world.dart
void main() {
  final s = Schema()
    ..tables['posts'] = {'id': 'uuid', 'parent_id': 'uuid', 'status': 'text', 'cancelled_at': 'timestamptz'}
    ..tables['profiles'] = {'id': 'uuid', 'role': 'text'}
    ..tables['places'] = {'code': 'text'}
    ..tables['posts']!.addAll({'place': 'text', 'by': 'uuid'})
    ..keys.addAll({'posts': 'id', 'profiles': 'id', 'places': 'code'})
    ..refs.addAll({'posts.place': 'places', 'posts.by': 'profiles'})
    ..allowed['profiles.role'] = ['guest', 'admin']
    ..allowed['posts.status'] = ['cancelled', 'live'];
  final rows = World(s).query('posts', const {});
  void check(bool ok, String why) => ok ? null : throw StateError(why);
  check(rows.length == 3, 'three rows');
  check(rows.every((r) => r['status'] == 'live'), 'good status picked');
  check(rows.every((r) => r['cancelled_at'] == null), 'nothing cancelled');
  check(rows.every((r) => r['parent_id'] != r['id']), 'no self-links');
  check(World(s).query('posts', {'id': 'eq.x'}).single['id'] == 'x', 'eq filter');
  check(_passes('b', 'in.("a","b")') && !_passes(null, 'not.is.null'), 'filters');
  check(rows.first['place'] == 'place-1' && rows.first['by'] == me, 'links by reference');
  check(World(s).query('profiles', const {}, onlyMine: true).single['role'] == 'admin', 'own row only');
  check(World(s).query('profiles', const {'id': 'eq.x'}, onlyMine: true).isEmpty, 'not someone else');
  check(World(s, null, 'guest').query('profiles', const {}).first['role'] == 'guest', 'another role');
  check(World(s..tables['log'] = {'event_id': 'uuid'}..keys['log'] = 'event_id').query('log', const {}).map((r) => r['event_id']).toSet().length == 3, 'own keys differ');
  final first = World(s).query('posts', const {}).first['id'];
  check(World(s).address('/posts/:id') == '/posts/$first', 'address');
  check(first != World(s).query('log', const {}).first['event_id'], 'ids differ between tables');
  print('world ok');
}
