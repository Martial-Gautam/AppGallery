// The fake backend's data: a small PostgREST over rows that come from a saved
// fixture file when there is one, or are built from the schema when not.
import 'dart:convert';
import 'dart:io';

import 'schema.dart';

const me = 'aaaaaaaa-0000-4000-8000-000000000001';
String fakeId(int n) => 'aaaaaaaa-0000-4000-8000-${n.toString().padLeft(12, '0')}';

const _reserved = {'select', 'order', 'limit', 'offset', 'on_conflict', 'columns', 'or', 'and'};
const _mine = {'user_id', 'owner_id', 'author_id', 'created_by', 'sender_id', 'host_id', 'target_user_id'};
const _names = ['Aarav Sharma', 'Priya Sharma', 'Kabir Mehta', 'Meera Iyer'];

typedef Row = Map<String, Object?>;

class World {
  World(this.schema, [String? fixtures])
      : saved = fixtures == null || !File(fixtures).existsSync()
            ? const {}
            : jsonDecode(File(fixtures).readAsStringSync()) as Map<String, dynamic>;
  final Schema schema;
  final Map<String, dynamic> saved;

  List<Row> query(String table, Map<String, String> q, {int n = 3, bool onlyMine = false}) {
    final cols = splitTop(q['select'] ?? '*').map((c) => c.trim()).toList();
    final limit = int.tryParse(q['limit'] ?? '') ?? 1000;
    final filters = {
      for (final e in q.entries)
        if (!_reserved.contains(e.key) && !e.key.contains('.')) e.key: e.value,
    };
    final rows = saved[table] as List?;
    if (rows != null && !onlyMine) {
      return [
        for (final (i, r) in rows.indexed)
          if (filters.entries.every((f) => _passes((r as Map)[f.key], f.value)))
            _project(table, cols, Row.from(r as Map), i),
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
    ].take(limit).toList();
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
        if (t.startsWith('bool')) return answers;
        if (t.startsWith(RegExp('int|bigint|smallint|numeric'))) return answers ? 3 : 0;
        if (t == 'text') return answers ? 'Sample' : '';
        if (t == 'uuid') return fakeId(2);
        if (t.startsWith('json')) return <String, Object?>{};
        return null;
    }
    return <Row>[];
  }

  Row _project(String table, List<String> cols, Row r, int i) {
    final known = schema.tables[table] ?? const <String, String>{};
    final out = Row();
    for (final raw in cols) {
      if (raw == '*') {
        for (final c in {...known.keys, ...r.keys}) {
          out[c] = r.containsKey(c) ? r[c] : value(table, c, i);
        }
        continue;
      }
      final embed = RegExp(r'^(?:(\w+):)?(\w+)(?:!\w+)*\(([\s\S]*)\)$').firstMatch(raw);
      if (embed != null) {
        final rel = embed.group(2)!;
        final many = schema.tables[rel]?.containsKey('${_one(table)}_id') ?? false;
        final child = query(rel, {
          'select': embed.group(3)!,
          if (many) '${_one(table)}_id': 'eq.${r['id']}',
          if (!many && r['${_one(rel)}_id'] != null) 'id': 'eq.${r['${_one(rel)}_id']}',
        });
        out[embed.group(1) ?? rel] = many ? child : child.firstOrNull;
        continue;
      }
      final parts = raw.split('::').first.replaceAll('"', '').split(':');
      final c = parts.last.split('->').first;
      out[parts.first] = r.containsKey(c) ? r[c] : value(table, c, i);
    }
    return out;
  }

  Object? value(String table, String c, int i, {String? type}) {
    final t = type ?? schema.tables[table]?[c] ?? '';
    final must = type != null || (schema.required[table]?.contains(c) ?? false);
    final allowed = schema.allowed['$table.$c'];
    if (allowed != null && allowed.isNotEmpty) {
      final good = allowed.where((v) => !RegExp(
          'cancel|reject|declin|delet|remov|block|expire|archiv|fail|ended|missed').hasMatch(v)).toList();
      return (good.isEmpty ? allowed : good)[i % (good.isEmpty ? allowed : good).length];
    }
    if (t.endsWith('[]')) return <Object?>[];
    if (t.startsWith('json')) {
      return schema.jsonLists.contains('$table.$c') ? <Object?>[] : <String, Object?>{};
    }
    if (t == 'uuid' || (t.isEmpty && (c == 'id' || c.endsWith('_id')))) {
      if (c == 'id') return fakeId(i + 2);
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
      return DateTime.now().toUtc().add(Duration(days: days, hours: -1)).toIso8601String();
    }
    if (t == 'date') return c.contains('birth') ? '${1960 + i * 14}-0${i + 1}-15' : '2026-12-${20 + i}';
    if (t.startsWith('time')) return '10:00:00';
    if (RegExp('^(int|bigint|smallint|serial)').hasMatch(t)) return 3 + i;
    if (RegExp('^(numeric|real|double|float|decimal)').hasMatch(t)) {
      return c.startsWith('lat') ? 26.9 : RegExp('^(lng|lon)').hasMatch(c) ? 75.8 : 1.5;
    }
    if (RegExp('url|path|photo|image|avatar|thumb|cover').hasMatch(c)) return c.contains('url') ? 'https://sample.invalid/$i.png' : 'sample/$i.png';
    if (c == 'gender') return i.isEven ? 'male' : 'female';
    if (c.contains('name')) return _names[i % 4];
    if (c.contains('phone')) return '+9198765432$i$i';
    if (c.contains('email')) return 'person$i@example.com';
    if (RegExp('title|subject').hasMatch(c)) return ["Sunday lunch at Dadi's", 'Diwali plans', 'New baby photos'][i % 3];
    if (RegExp('body|content|text|message|caption|note|description|bio').hasMatch(c)) return 'Sample message ${i + 1} for the gallery.';
    return must ? 'Sample ${c.replaceAll('_', ' ')}' : null;
  }
}

String _one(String t) => t.endsWith('ies')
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

/// Self-check: dart run spike/world.dart
void main() {
  final s = Schema()
    ..tables['posts'] = {'id': 'uuid', 'parent_id': 'uuid', 'status': 'text', 'cancelled_at': 'timestamptz'}
    ..allowed['posts.status'] = ['cancelled', 'live'];
  final rows = World(s).query('posts', const {});
  void check(bool ok, String why) => ok ? null : throw StateError(why);
  check(rows.length == 3, 'three rows');
  check(rows.every((r) => r['status'] == 'live'), 'good status picked');
  check(rows.every((r) => r['cancelled_at'] == null), 'nothing cancelled');
  check(rows.every((r) => r['parent_id'] != r['id']), 'no self-links');
  check(World(s).query('posts', {'id': 'eq.x'}).single['id'] == 'x', 'eq filter');
  check(_passes('b', 'in.("a","b")') && !_passes(null, 'not.is.null'), 'filters');
  print('world ok');
}
