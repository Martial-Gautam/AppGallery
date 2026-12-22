// Reads a Supabase repo's migrations: tables, column types, required columns,
// allowed values and what each database function returns.
// ponytail: regex over SQL; replay into a real Postgres in CI if it misreads.
import 'dart:convert';
import 'dart:io';

class Schema {
  final tables = <String, Map<String, String>>{};
  final required = <String, Set<String>>{};
  final jsonLists = <String>{}; // "table.column" whose default is '[]'
  final allowed = <String, List<String>>{}; // "table.column"
  final functions = <String, (String, Object)>{}; // setof | table | scalar
  final reads = <String>{}; // STABLE or IMMUTABLE functions
  final refs = <String, String>{}; // "table.column" → the table it points at
  final keys = <String, String>{}; // table → its one-column primary key
  final patterns = <String, String>{}; // "table.column" → its regex CHECK
  final _enums = <String, List<String>>{};

  /// The table with one row per signed-in person: its key is the login's id.
  late final account = tables.containsKey('profiles') ? 'profiles'
      : tables.containsKey('users') ? 'users'
      : keys.entries.where((e) => refs['${e.key}.${e.value}'] == 'users').firstOrNull?.key;

  /// Whether this column holds the id of a signed-in person.
  bool isPerson(String table, String c) =>
      const {'users', 'profiles'}.contains(refs['$table.$c']) || refs['$table.$c'] == account && account != null;

  /// Reuse the SQL parser's output, never the mutable state of another visit.
  static Schema prepared(String path, String? migrations) {
    if (migrations == null || migrations.isEmpty) return Schema();
    try {
      final data = jsonDecode(File(path).readAsStringSync()) as Map;
      if (data['schemaVersion'] == 1) {
        final s = Schema();
        (data['tables'] as Map).forEach((table, cols) => s.tables[table] = Map<String, String>.from(cols));
        (data['required'] as Map).forEach((key, fields) => s.required[key] = Set<String>.from(fields));
        (data['allowed'] as Map).forEach((key, values) => s.allowed[key] = List<String>.from(values));
        (data['functions'] as Map).forEach((key, pair) {
          final kind = pair[0] as String;
          s.functions[key] = (kind, kind == 'table' ? Map<String, String>.from(pair[1]) : pair[1] as String);
        });
        s.jsonLists.addAll(List<String>.from(data['jsonLists']));
        s.reads.addAll(List<String>.from(data['reads']));
        s.refs.addAll(Map<String, String>.from(data['refs']));
        s.keys.addAll(Map<String, String>.from(data['keys']));
        s.patterns.addAll(Map<String, String>.from(data['patterns']));
        return s;
      }
    } on FileSystemException {
      // Standalone harness without a prepared schema.
    } on FormatException {
      // Interrupted preparation.
    } on TypeError {
      // Incompatible metadata.
    }
    return Schema.load(migrations);
  }

  /// An app with no migrations gets an empty schema; rows are then guessed
  /// from the columns it asks for.
  static Schema load(String? dir) {
    final s = Schema();
    if (dir == null || dir.isEmpty) return s;
    final files = Directory(dir).listSync().whereType<File>()
        .where((f) => f.path.endsWith('.sql')).toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final f in files) {
      final sql = f.readAsStringSync().replaceAll(RegExp(r'--[^\n]*'), '');
      s._functions(sql);
      // Function bodies hold their own semicolons and SQL; drop them first.
      final flat = sql.replaceAll(RegExp(r'\$(\w*)\$[\s\S]*?\$\1\$'), "''");
      flat.split(';').forEach(s._statement);
    }
    // An enum column allows the enum's values.
    for (final MapEntry(key: t, value: cols) in s.tables.entries) {
      for (final MapEntry(key: c, value: type) in cols.entries) {
        if (s._enums[_name(type)] case final values?) {
          s.allowed.putIfAbsent('$t.$c', () => values);
          cols[c] = 'text';
        }
      }
    }
    return s;
  }

  static String _name(String raw) =>
      raw.replaceAll('"', '').split('.').last.toLowerCase();

  static final _typeEnd = RegExp(
    r'\s+(DEFAULT|NOT|NULL|PRIMARY|REFERENCES|UNIQUE|CHECK|GENERATED|CONSTRAINT|COLLATE)\b',
    caseSensitive: false,
  );

  void _column(String table, String def) {
    final m = RegExp(r'^"?(\w+)"?\s+([\s\S]+)$').firstMatch(def.trim());
    if (m == null) return;
    final col = m.group(1)!.toLowerCase();
    if (const {'constraint', 'primary', 'unique', 'foreign', 'check', 'exclude', 'like'}
        .contains(col)) {
      return;
    }
    final rest = m.group(2)!;
    final end = _typeEnd.firstMatch(rest);
    tables[table]![col] =
        (end == null ? rest : rest.substring(0, end.start)).trim().toLowerCase();
    if (RegExp(r'NOT\s+NULL|PRIMARY\s+KEY', caseSensitive: false).hasMatch(rest)) {
      (required[table] ??= {}).add(col);
    }
    if (RegExp(r'PRIMARY\s+KEY', caseSensitive: false).hasMatch(rest)) keys[table] = col;
    if (RegExp(r'REFERENCES\s+([\w."]+)', caseSensitive: false).firstMatch(rest) case final r?) {
      refs['$table.$col'] = _name(r.group(1)!);
    }
    if (RegExp(r"\b" + col + r"\s*~\s*'([^']+)'", caseSensitive: false).firstMatch(rest) case final p?) {
      patterns['$table.$col'] = p.group(1)!;
    }
    if (RegExp(r"DEFAULT\s+'\[", caseSensitive: false).hasMatch(rest)) {
      jsonLists.add('$table.$col');
    }
  }

  void _constraint(String table, String part) {
    final key = RegExp(r'FOREIGN\s+KEY\s*\(\s*"?(\w+)"?\s*\)\s*REFERENCES\s+([\w."]+)', caseSensitive: false)
        .firstMatch(part);
    final own = RegExp(r'PRIMARY\s+KEY\s*\(\s*"?(\w+)"?\s*\)', caseSensitive: false).firstMatch(part);
    if (own != null) keys[table] = own.group(1)!.toLowerCase();
    if (key != null) refs['$table.${key.group(1)!.toLowerCase()}'] = _name(key.group(2)!);
  }

  static final _quoted = RegExp(r"'([^']*)'");

  void _statement(String stmt) {
    final type = RegExp(r'CREATE\s+TYPE\s+([\w."]+)\s+AS\s+ENUM\s*\(([\s\S]*)\)', caseSensitive: false)
        .firstMatch(stmt);
    if (type != null) {
      _enums[_name(type.group(1)!)] = [for (final v in _quoted.allMatches(type.group(2)!)) v.group(1)!];
      return;
    }
    final more = RegExp(r"ALTER\s+TYPE\s+([\w.]+)\s+ADD\s+VALUE\s+(?:IF\s+NOT\s+EXISTS\s+)?'([^']*)'", caseSensitive: false)
        .firstMatch(stmt);
    if (more != null) {
      _enums[_name(more.group(1)!)]?.add(more.group(2)!);
      return;
    }
    final create = RegExp(
      r'CREATE TABLE\s+(?:IF NOT EXISTS\s+)?([\w."]+)\s*\(([\s\S]*)\)',
      caseSensitive: false,
    ).firstMatch(stmt);
    final alter = RegExp(
      r'ALTER TABLE\s+(?:IF EXISTS\s+)?(?:ONLY\s+)?([\w."]+)([\s\S]*)',
      caseSensitive: false,
    ).firstMatch(stmt);
    if (create == null && alter == null) return;
    final table = _name((create ?? alter)!.group(1)!);
    tables.putIfAbsent(table, () => {});
    if (create != null) {
      for (final c in splitTop(create.group(2)!)) {
        _column(table, c);
        _constraint(table, c);
      }
    } else {
      for (final part in splitTop(alter!.group(2)!)) {
        _constraint(table, part);
        final add = RegExp(r'^\s*ADD COLUMN\s+(?:IF NOT EXISTS\s+)?([\s\S]+)$',
            caseSensitive: false).firstMatch(part);
        if (add != null) _column(table, add.group(1)!);
        final drop = RegExp(r'^\s*DROP COLUMN\s+(?:IF EXISTS\s+)?"?(\w+)',
            caseSensitive: false).firstMatch(part);
        if (drop != null) tables[table]!.remove(drop.group(1)!.toLowerCase());
      }
    }
    for (final m in RegExp(
      r"\(?\b(\w+)\)?\s*(?:=\s*ANY\s*\(+\s*ARRAY\[([^\]]*)\]|IN\s*\(('[^)]*)\))",
      caseSensitive: false,
    ).allMatches(stmt)) {
      allowed['$table.${m.group(1)!.toLowerCase()}'] = RegExp(r"'([^']*)'")
          .allMatches(m.group(2) ?? m.group(3)!)
          .map((v) => v.group(1)!)
          .toList();
    }
  }

  void _functions(String sql) {
    final head = RegExp(
      r'CREATE\s+(?:OR\s+REPLACE\s+)?FUNCTION\s+([\w."]+)\s*\(([\s\S]*?)\)\s*RETURNS\s+([\s\S]*?)(?:\$\w*\$)([\s\S]*?)\$\w*\$([^;]*)',
      caseSensitive: false,
    );
    for (final m in head.allMatches(sql)) {
      final name = _name(m.group(1)!);
      final decl = m.group(3)!;
      if (RegExp(r'\b(STABLE|IMMUTABLE)\b', caseSensitive: false)
          .hasMatch('$decl ${m.group(5)}')) {
        reads.add(name);
      } else {
        reads.remove(name);
      }
      final setof = RegExp(r'^SETOF\s+([\w."]+)', caseSensitive: false).firstMatch(decl);
      final table = RegExp(r'^TABLE\s*\(([\s\S]*)\)', caseSensitive: false).firstMatch(decl);
      if (setof != null) {
        functions[name] = ('setof', _name(setof.group(1)!));
      } else if (table != null) {
        functions[name] = ('table', {
          for (final c in splitTop(table.group(1)!))
            if (c.trim().contains(RegExp(r'\s')))
              c.trim().split(RegExp(r'\s+')).first.replaceAll('"', '').toLowerCase():
                  c.trim().split(RegExp(r'\s+')).skip(1).join(' ').toLowerCase(),
        });
      } else {
        final what = decl.trim().split(RegExp(r'\s')).first;
        functions[name] = ('scalar', what.contains('(') ? what.toLowerCase() : _name(what));
      }
    }
  }
}

List<String> splitTop(String s) {
  final out = <String>[];
  var depth = 0, start = 0;
  for (var i = 0; i < s.length; i++) {
    if (s[i] == '(') depth++;
    if (s[i] == ')') depth--;
    if (s[i] == ',' && depth == 0) {
      out.add(s.substring(start, i));
      start = i + 1;
    }
  }
  return (out..add(s.substring(start))).where((x) => x.trim().isNotEmpty).toList();
}

/// dart run schema.dart <migrations dir> [--json <file>] [table…]
void main(List<String> a) {
  final s = Schema.load(a.first);
  if (a.length == 3 && a[1] == '--json') {
    File(a[2]).writeAsStringSync(
      jsonEncode({
        'schemaVersion': 1,
        'jsonLists': s.jsonLists.toList(),
        'tables': s.tables,
        'allowed': s.allowed,
        'reads': s.reads.toList(),
        'required': {for (final e in s.required.entries) e.key: e.value.toList()},
        'refs': s.refs,
        'keys': s.keys,
        'patterns': s.patterns,
        'account': s.account,
        'functions': {
          for (final e in s.functions.entries) e.key: [e.value.$1, e.value.$2],
        },
      }),
    );
    return;
  }
  print('account table: ${s.account}');
  print('tables ${s.tables.length}, functions ${s.functions.length} '
      '(${s.reads.length} read-only), allowed lists ${s.allowed.length}');
  for (final t in a.skip(1)) {
    print('$t: ${s.tables[t] ?? s.functions[t]}\n  required: ${s.required[t]}');
  }
}
