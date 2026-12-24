import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

class Scan extends RecursiveAstVisitor<void> {
  final routes = <AstNode, String>{};
  final builders = <String, Expression>{};
  final uses = <String, List<int>>{};
  final clocks = <AstNode>[];
  bool unsafe = false;

  void call(AstNode node, String name, ArgumentList args) {
    if (name == 'DateTime.now' && args.arguments.isEmpty) clocks.add(node);
    if (name == 'ShellRoute' || name == 'StatefulShellRoute') unsafe = true;
    if (name != 'GoRoute') return;
    final named = {
      for (final a in args.arguments.whereType<NamedExpression>())
        a.name.label.name: a.expression,
    };
    final path = named['path'];
    final builder = named['builder'];
    if (path is! SimpleStringLiteral ||
        builder is! FunctionExpression ||
        named.keys.any(
          (k) => !{'path', 'builder', 'name', 'routes'}.contains(k),
        ) ||
        (named.containsKey('routes') && named['routes'] is! ListLiteral)) {
      unsafe = true;
      return;
    }
    AstNode? parent = node.parent;
    while (parent != null && !routes.containsKey(parent)) {
      parent = parent.parent;
    }
    final prefix = routes[parent];
    if ((prefix == null) != path.value.startsWith('/') ||
        !RegExp(r'^[/a-zA-Z0-9_-]+$').hasMatch(path.value))
      unsafe = true;
    final route = prefix == null
        ? path.value
        : '${prefix == '/' ? '' : prefix}/${path.value}';
    if (builders.containsKey(route)) unsafe = true;
    routes[node] = route;
    builders[route] = builder;
  }

  @override
  void visitPrefixedIdentifier(PrefixedIdentifier node) {
    if (node.prefix.name == 'DateTime' && node.identifier.name == 'now') {
      clocks.add(node);
    }
    super.visitPrefixedIdentifier(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    call(
      node,
      node.target == null
          ? node.methodName.name
          : '${node.target}.${node.methodName.name}',
      node.argumentList,
    );
    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    call(node, node.constructorName.toSource(), node.argumentList);
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.name == 'redirect' || node.name == 'initialLocation')
      unsafe = true;
    (uses[node.name] ??= []).add(node.offset);
  }

  Map<String, Object?> describe(CompilationUnit unit) {
    final imports = <Map<String, Object?>>[];
    for (final d in unit.directives) {
      if (d is LibraryDirective) continue;
      if (d is! NamespaceDirective ||
          d.configurations.isNotEmpty ||
          d.uri.stringValue == null ||
          d is ImportDirective && d.deferredKeyword != null) {
        unsafe = true;
        continue;
      }
      final prefix = d is ImportDirective ? d.prefix?.name : null;
      final owners = <String>{};
      for (final pos in uses[prefix] ?? <int>[]) {
        final route = builders.entries
            .where((e) => e.value.offset <= pos && pos < e.value.end)
            .firstOrNull
            ?.key;
        owners.add(route ?? '/');
      }
      imports.add({'uri': d.uri.stringValue, 'owners': owners.toList()});
    }
    return {
      'imports': imports,
      'unsafe': unsafe,
      'routes': builders.keys.toList(),
    };
  }
}

void main(List<String> args) {
  final result = <String, Object?>{};
  final clock = args.isEmpty ? null : DateTime.parse(args[0]).toUtc();
  final sources = Directory(
    'lib',
  ).listSync(recursive: true, followLinks: false);
  var index = 0;
  for (final file in sources.whereType<File>()) {
    if (!file.path.endsWith('.dart')) continue;
    var text = file.readAsStringSync();
    final parsed = parseString(content: text, path: file.path);
    final scan = Scan();
    for (final declaration in parsed.unit.declarations) {
      declaration.accept(scan);
    }
    if (clock == null) {
      result[file.path] = scan.describe(parsed.unit);
    } else if (scan.clocks.isNotEmpty) {
      final fixed =
          'DateTime.fromMillisecondsSinceEpoch(${clock.millisecondsSinceEpoch}, isUtc: true).toLocal()';
      // Top-level function references work in const expressions, too.
      final helper = '_screenwalkFixedNow${index++}';
      if (scan.clocks.any((node) => node is PrefixedIdentifier)) {
        text += '\nDateTime $helper() => $fixed;\n';
      }
      for (final node in scan.clocks.reversed) {
        text = text.replaceRange(
          node.offset,
          node.end,
          node is PrefixedIdentifier ? helper : fixed,
        );
      }
      final dest = File('${args[1]}/${file.path}');
      dest.parent.createSync(recursive: true);
      dest.writeAsStringSync(text);
    }
  }
  stdout.write(jsonEncode(result));
}
