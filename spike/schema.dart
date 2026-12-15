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

  static Schema load(String dir) {
    final s = Schema();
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
    if (RegExp(r"DEFAULT\s+'\[", caseSensitive: false).hasMatch(rest)) {
      jsonLists.add('$table.$col');
    }
  }

  void _statement(String stmt) {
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
      }
    } else {
      for (final part in splitTop(alter!.group(2)!)) {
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
        functions[name] = ('scalar', decl.trim().split(RegExp(r'\s')).first.toLowerCase());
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
    File(a[2]).writeAsStringSync(jsonEncode({
      'tables': s.tables, 'allowed': s.allowed, 'reads': s.reads.toList(),
      'required': {for (final e in s.required.entries) e.key: e.value.toList()},
      'functions': {for (final e in s.functions.entries) e.key: [e.value.$1, e.value.$2]},
    }));
    return;
  }
  print('tables ${s.tables.length}, functions ${s.functions.length} '
      '(${s.reads.length} read-only), allowed lists ${s.allowed.length}');
  for (final t in a.skip(1)) {
    print('$t: ${s.tables[t] ?? s.functions[t]}\n  required: ${s.required[t]}');
  }
}
