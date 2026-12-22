#!/usr/bin/env python3
"""openers.py <app copy> <out dir>

For every popup and screen that tapping did not reach, writes a way to open it
straight from the app's own code, with sample values for what it is given:
test/_appgallery/openers.dart, and a few lines at the end of the app's files so
private code can be called. Only ever used on a copy of the app.
"""
import json, os, pathlib, re, shutil, sys
from pack import call_sites

CLASS = re.compile(r'^((?:abstract |final |sealed |base |interface |mixin )*)(class|mixin|enum) (\w+)(<[^{]*?>)?([^{;]*)\{', re.M)
SCREEN = re.compile(r'(Screen|Page|Viewer|Sheet|Dialog)$')
OPEN, CLOSE = '([{', ')]}'

def mask(code):
    """The code with comments and strings blanked out, every position kept."""
    blank = lambda m: re.sub(r'[^\n]', ' ', m[0])
    return re.sub(r"//[^\n]*|/\*.*?\*/|r?'''.*?'''|r?\"\"\".*?\"\"\"|r'[^'\n]*'|r\"[^\"\n]*\"|'(?:\\.|[^'\\\n])*'|\"(?:\\.|[^\"\\\n])*\"", blank, code, flags=re.S)

def end(code, i):
    """Where the bracket that opens at i closes."""
    depth = 0
    for j in range(i, len(code)):
        if code[j] in OPEN: depth += 1
        elif code[j] in CLOSE:
            depth -= 1
            if not depth: return j
    return len(code) - 1

def split(s, sep=','):
    """s cut at each sep that is not inside brackets."""
    out, depth, last = [], 0, 0
    for i, c in enumerate(s):
        if c in OPEN or c == '<': depth += 1
        elif c in CLOSE or c == '>' and s[i - 1:i] != '=': depth -= 1
        elif c == sep and not depth: out.append(s[last:i]); last = i + 1
    return [x.strip() for x in out + [s[last:]] if x.strip()]

def params(s):
    """'int a, {required this.b, C? c}' -> [(name, type or None, named, required)]"""
    out = []
    for part in split(s):
        kind = part[0] if part[0] in '[{' else ''
        for p in split(part[1:-1]) if kind else [part]:
            must = 'required ' in p or not kind
            p = re.sub(r'^(?:@\w+(?:\([^)]*\))?\s*|required\s+|final\s+|covariant\s+)+', '', split(p, '=')[0]).strip()
            if m := re.fullmatch(r'(?:(.*\S)\s+)?(?:(this|super)\.)?(\w+)', p, re.S):
                out.append((m[3], m[1] or (m[2] and f'{m[2]}.'), kind == '{', must))
    return out

class Code:
    def __init__(self, app):
        self.src, self.classes, self.typedefs, self.functions, self.twins, self.sees = {}, {}, {}, {}, {}, {}
        for f in sorted((app / 'lib').rglob('*.dart')):
            name, code = str(f.relative_to(app)), mask(f.read_text(errors='replace'))
            self.src[name] = code
            self.sees[name] = {i.split('/')[-1] for i in re.findall(r"^import\s+'([^']+)'", f.read_text(errors='replace'), re.M)}
            for m in re.finditer(r'^typedef (\w+)(?:<[^=]*>)? = ([^;]+);', code, re.M): self.typedefs[m[1]] = ' '.join(m[2].split())
            spans = []
            for m in CLASS.finditer(code):
                a, b = m.end() - 1, end(code, m.end() - 1); spans.append((m.start(), b))
                one = dict(file=name, kind=m[2], abstract='abstract' in m[1] or 'sealed' in m[1], generic=bool(m[4]),
                                          head=' '.join(m[5].split()), start=m.start(), end=b, body=code[a + 1:b], at=a + 1)
                self.classes.setdefault(m[3], one); self.twins.setdefault(m[3], []).append(one)
            top = [m for m in self.members(code, 0) if not any(a <= m['start'] <= b for a, b in spans)]
            self.functions[name] = top

    def look_from(self, file):
        """Where two classes share a name, use the one this file knows."""
        for n, them in self.twins.items():
            if len(them) > 1:
                self.classes[n] = next((c for c in them if c['file'] == file), None) or next((c for c in them if c['file'].split('/')[-1] in self.sees[file]), them[0])

    @staticmethod
    def members(body, at):
        """The functions written directly in this body."""
        out, depth, i = [], 0, 0
        while i < len(body):
            c = body[i]
            if c == '(' and not depth and (m := re.search(r'([\w.]+)\s*(<[^()]*>)?\s*$', body[max(0, i - 200):i])):
                j = end(body, i)
                after = re.match(r'\s*(?:async\*?|sync\*)?\s*(\{|=>|;|:)', body[j + 1:])
                head = re.split(r'[;{}]', body[max(0, i - 200):i])[-1]
                if after and '=' not in head.replace('=>', '') and m[1] not in ('if', 'for', 'while', 'switch', 'assert', 'super', 'this'):
                    k = j + after.end()
                    if after[1] == '{': stop = end(body, k)
                    else:
                        depth2, stop = 0, k
                        while stop < len(body) and (depth2 or body[stop] != ';'):
                            depth2 += (body[stop] in OPEN) - (body[stop] in CLOSE); stop += 1
                    out.append(dict(name=m[1], params=params(body[i + 1:j]), start=at + i, end=at + stop, static='static ' in head,
                                    generic=bool(m[2]), factory='factory ' in head, getter=False))
                    i = stop + 1; continue
                i = j + 1; continue
            if c in OPEN: depth += 1
            elif c in CLOSE: depth -= 1
            i += 1
        return out

    def fields(self, cls):
        return {m[2]: m[1].strip() for m in re.finditer(r'^\s*(?:late )?final ([^=;]+?)\s+(\w+)(?: =[^;]*)?;', self.classes[cls]['body'], re.M)}

    def base(self, cls):
        m = re.search(r'extends (\w+)(?:<(\w+)>)?', self.classes[cls]['head'])
        return (m[1], m[2]) if m else (None, None)

    def builders(self, cls):
        """Its constructors, the plain one first."""
        c = self.classes[cls]
        all_ = [m for m in self.members(c['body'], c['at']) if m['name'].split('.')[0] == cls]
        return sorted(all_, key=lambda m: m['name'] != cls)

class Maker:
    """Writes Dart that makes a sample value of any type the app uses."""
    def __init__(self, code, has_provider):
        self.code, self.has_provider, self.files = code, has_provider, {}

    def prefix(self, file):
        # A part of a bigger file is reached through that file.
        if m := re.search(r"^part of\s+(['\"])(.+?)\1", (app / file).read_text(errors='replace'), re.M):
            file = str((app / file).parent.joinpath(m[2]).resolve().relative_to(app.resolve()))
        return self.files.setdefault(file, f'f{len(self.files)}')

    def type(self, t):
        """The type as openers.dart can name it."""
        def one(m):
            n = m[0]
            if n in self.code.classes:
                if n[0] == '_': raise Cannot(n)
                return f"{self.prefix(self.code.classes[n]['file'])}.{n}"
            if n in self.code.typedefs: return self.type(self.code.typedefs[n])
            return n
        return re.sub(r'(?<![\w.])\w+', one, t)

    def value(self, t, name, deep=0):
        t = ' '.join(t.split())
        if t.endswith('?'):
            try: return self.value(t[:-1], name, deep + 1)
            except Cannot: return 'null'
        if deep > 5: raise Cannot(t)
        if t in self.code.typedefs: return self.value(self.code.typedefs[t], name, deep)
        simple = {'String': f"sample.text('{name}')", 'int': f"sample.number('{name}')", 'double': '1.0', 'num': '1', 'bool': 'true', 'Object': f"sample.text('{name}')",
                  'dynamic': 'null', 'DateTime': 'DateTime.now()', 'Duration': 'const Duration(seconds: 3)', 'BuildContext': 'context', 'Widget': 'const SizedBox()',
                  'Color': 'const Color(0xff888888)', 'IconData': 'Icons.star', 'Uri': "Uri.parse('https://example.com')", 'Rect': 'const Rect.fromLTWH(20, 300, 200, 60)',
                  'Offset': 'const Offset(200, 300)', 'Size': 'const Size(200, 200)', 'ScrollController': 'ScrollController()', 'TextEditingController': 'TextEditingController()',
                  'FocusNode': 'FocusNode()', 'PageController': 'PageController()', 'VoidCallback': '() {}', 'WidgetBuilder': '(_) => const SizedBox()', 'AsyncCallback': '() async {}', 'Uint8List': 'sample.picture',
                  'ImageProvider': 'MemoryImage(sample.picture)', 'ThemeData': 'Theme.of(context)', 'Key': 'UniqueKey()', 'TextStyle': 'const TextStyle()', 'EdgeInsets': 'EdgeInsets.zero'}
        if t in simple: return simple[t]
        if m := re.fullmatch(r'(.*?)\s*\bFunction(?:<.*?>)?\((.*)\)', t): return self.closure(m[1] or 'dynamic', len(split(m[2])), m[2], name, deep)
        if m := re.fullmatch(r'\((.*)\)', t): # a record
            if m[1].startswith('{'): return '(' + ', '.join(f'{n}: {self.value(kind, n, deep + 1)}' for n, kind, _, _ in params(m[1])) + ')'
            parts = split(m[1])
            return '(' + ', '.join(self.value(p, name, deep + 1) for p in parts) + (',' if len(parts) == 1 else '') + ')'
        if m := re.fullmatch(r'(\w+)<(.*)>', t):
            outer, inner = m[1], split(m[2])
            if outer in ('ValueChanged', 'ValueSetter'): return '(_) {}'
            if outer in ('ValueGetter', 'AsyncValueGetter', 'AsyncValueSetter'): return self.closure(f"Future<{inner[0]}>" if 'Async' in outer else inner[0], int('Setter' in outer), '', name, deep)
            if outer in ('Future', 'FutureOr'): return 'Future.value()' if inner[0] == 'void' else f'Future.value({self.value(inner[0], name, deep + 1)})'
            if outer == 'Stream': return f'const Stream<{self.type(inner[0])}>.empty()'
            if outer in ('List', 'Iterable', 'Set'):
                a, b = '{}' if outer == 'Set' else '[]'
                try: one = self.value(inner[0], re.sub(r'(?<=[a-z])s$', '', name), deep + 1)
                except Cannot: one = ''
                return f'<{self.type(inner[0])}>{a}{one}{b}'
            if outer == 'Map': return f"<{', '.join(map(self.type, inner))}>{{}}"
            if outer in ('ValueNotifier', 'ValueListenable'): return f'ValueNotifier<{self.type(inner[0])}>({self.value(inner[0], name, deep + 1)})'
            if outer in ('GlobalKey', 'Animation'): return 'GlobalKey()' if outer == 'GlobalKey' else 'const AlwaysStoppedAnimation(1.0)'
        if t in self.code.classes: return self.object(t, deep)
        raise Cannot(t)

    def closure(self, result, count, inside, name, deep):
        named = re.search(r'\{(.*)\}', inside)
        if named: count -= 1
        args = ', '.join(['_' + 'x' * i for i in range(count)] + ([f"{{{', '.join(re.sub(r'(\w+)$', r'\1', p) for p in split(re.sub(r'(?<![\w.])([A-Z]\w*)', lambda m: self.type(m[1]), named[1])))}}}"] if named else []))
        if result == 'void': return f'({args}) {{}}'
        if result == 'Future<void>': return f'({args}) async {{}}'
        if 'Widget' in result: return f'({args}) => const SizedBox()'
        return f'({args}) => {self.value(result, name, deep + 1)}'

    def object(self, cls, deep):
        c = self.code.classes[cls]
        if cls[0] == '_' or c['generic'] or c['kind'] == 'mixin': raise Cannot(cls)
        at = f"{self.prefix(c['file'])}.{cls}"
        if c['kind'] == 'enum': return f'{at}.values.first'
        if self.has_provider and self.code.base(cls)[0] in ('ChangeNotifier', 'ValueNotifier') or 'with ChangeNotifier' in c['head']:
            if re.search(rf'\b{cls}>|create: \([\w, ]*\) =>\s*{cls}\b', self.code.src.get('lib/main.dart', '')) or any(f'read<{cls}>' in s for s in self.code.src.values()):
                return f'Provider.of<{at}>(context, listen: false)'
        builders = self.code.builders(cls)
        for m in builders: # from a row of the data, as the app itself does it
            given = [p for p in m['params'] if p[3]]
            if '.' in m['name'] and '._' not in m['name'] and len(given) == 1 and (given[0][1] or '').startswith('Map<String'):
                row = f"{self.prefix(c['file'])}.{m['name']}(sample.row('{cls}'))"
                plain = next((b for b in builders if b['name'] == cls), None)
                try: return f"sample.either(() => {row}, () => {at}({self.args(plain, cls, deep + 1, '')}))" if plain and not c['abstract'] else row
                except Cannot: return row
        if c['abstract'] and not any(m['factory'] for m in builders):
            for other, o in self.code.classes.items():
                if re.search(rf'\b(extends|implements) {cls}\b', o['head']) and not o['abstract']:
                    try: return self.object(other, deep + 1)
                    except Cannot: pass
            raise Cannot(cls)
        if not builders: return f'{at}()'
        why = None
        for m in builders:
            if '._' in m['name'] or c['abstract'] and not m['factory']: continue
            try: return f"{self.prefix(c['file'])}.{m['name']}({self.args(m, cls, deep + 1, '')})"
            except Cannot as e: why = e
        if m := re.search(rf'static (?:final|const|late final)\s+(?:{cls}\s+)?(\w+)\s*=\s*(?:const )?{cls}\b', c['body']): return f'{at}.{m[1]}'
        raise why or Cannot(cls)

    def given(self, m, cls):
        """What a function must be given, each with its type."""
        for name, t, named, must in m['params']:
            if t == 'super.' and not must: continue
            if t in ('this.', 'super.'):
                t = self.code.fields(cls).get(name) if cls in self.code.classes else None
            if must or (named and name in ('person', 'event', 'post')): yield name, t or 'dynamic', named

    def args(self, m, cls, deep, pass_on):
        """Its arguments: the values, or places in the list [pass_on]."""
        return ', '.join((f'{n}: ' if named else '') + (f'{pass_on}[{i}]' if pass_on else self.value(t, n, deep)) for i, (n, t, named) in enumerate(self.given(m, cls)))

class Cannot(Exception): pass

def main(app, out):
    code = Code(app)
    maker = Maker(code, '"provider"' in next((p.read_text() for d in [app, *app.parents] if (p := d / '.dart_tool/package_config.json').exists()), ''))
    reached, seen, where = set(), set(), {}
    for f in sorted(out.glob('*/*.json')):
        try: r = json.loads(f.read_text())
        except ValueError: continue # stopped halfway through saving
        if r.get('path', '').startswith('+'): continue
        for pop in r.get('popups', []):
            if pop['shots'] and f.parent.name == 'full': reached |= set(pop['places'])
        seen |= set(r.get('seen', []))
        if r.get('reached') and f.parent.name == 'full':
            for w in r.get('base', []): where.setdefault(w, r['path'])
    plans, stubs, left, deferred, roles = {}, {}, [], [], {}

    def plan(site, cls, m, pathfile):
        """One way in: show [cls] if there is one, then call [m] if there is one."""
        n, parts = len(plans), {}
        code.look_from(pathfile)
        owner, widget = cls, cls
        if cls:
            base, of = code.base(cls)
            if code.classes[cls]['kind'] == 'mixin': # whoever uses it
                cls = next((n for n, c in code.classes.items() if c['file'] == pathfile and c['kind'] == 'class' and re.search(rf'\bwith\b[^{{]*\b{cls}\b', c['head'])), cls)
            if code.classes[cls]['kind'] != 'class': raise Cannot(f'mixin {cls}')
            if base in ('State', 'ConsumerState'): widget = of
            static = m and m['static']
            if static: widget = owner = None
            elif base not in ('State', 'ConsumerState', 'StatelessWidget', 'StatefulWidget'): raise Cannot(f'{cls}, which is not a widget')
        if widget:
            parts['widget'] = f"'{widget}'"
            if widget in where: parts['route'] = json.dumps(where[widget])
            ctor = next(iter(code.builders(widget)), dict(name=widget, params=[]))
            if code.classes[widget]['generic']: raise Cannot(widget)
            try:
                values = [maker.value(t, name) for name, t, _ in maker.given(ctor, widget)]
                home = code.classes[widget]['file']
                stubs.setdefault(home, []).append(f"Widget appGalleryShow{n}(List<dynamic> a) => {ctor['name']}({maker.args(ctor, widget, 0, 'a')});")
                parts['show'] = f"(context) => {maker.prefix(home)}.appGalleryShow{n}([{', '.join(values)}])"
            except Cannot:
                if 'route' not in parts: raise
        if m:
            if m['name'] == 'build' or m.get('generic') and not m['static'] and cls: raise Cannot('a button inside build')
            values = [maker.value(t, name) for name, t, _ in maker.given(m, cls)]
            target = f'{cls}.' if cls and m['static'] else f'(s as {owner}).' if owner else ''
            stubs.setdefault(pathfile, []).append(f"void appGalleryCall{n}(Object? s, List<dynamic> a) {{ {target}{m['name']}({maker.args(m, cls, 0, 'a')}); }}")
            parts['call'] = f"(s, context) => {maker.prefix(pathfile)}.appGalleryCall{n}(s, [{', '.join(values)}])"
            if owner:
                stubs[pathfile].append(f'bool appGalleryIs{n}(Object s) => s is {owner};')
                parts['isIt'] = f'{maker.prefix(pathfile)}.appGalleryIs{n}'
        title = re.sub(r'^_', '', m['name']) if m else widget
        key = f'+{n}.{widget or ""}.{title}'
        if m and not cls:
            first = int(site.rsplit(':', 1)[1])
            before = '\n'.join(code.src[pathfile].splitlines()[:first-1])[m['start']:]
            guard = re.search(r'\.role\s*!=\s*\w+\.(\w+)\s*\)\s*return\s*;', before)
            if guard:
                roles[key] = guard[1]
        plans[key] = f"Opener('{site}', '{title}', {', '.join(f'{k}: {v}' for k, v in parts.items())})"

    def attempt(site, *a):
        # A plan that cannot be finished leaves nothing behind.
        keep = {f: list(s) for f, s in stubs.items()}
        try: plan(site, *a); return True
        except Cannot as e:
            stubs.clear(); stubs.update(keep); left.append(f'{site}: needs {e}')

    tried = set()
    for file, spans in call_sites(app).items():
        src = code.src[file]
        starts = [0] + [m.end() for m in re.finditer('\n', src)]
        for a, b in spans:
            if any(f'{file}:{i}' in reached for i in range(a, b + 1)): continue
            at = starts[a - 1] + len(src[starts[a - 1]:].split('\n')[0]) - 1
            code.look_from(file)
            cls = next((n for n, c in code.classes.items() if c['file'] == file and c['start'] <= at <= c['end']), None)
            pool = code.members(code.classes[cls]['body'], code.classes[cls]['at']) if cls else code.functions[file]
            m = next((m for m in pool if m['start'] <= at <= m['end'] + 1), None)
            if not m or (file, cls, m['name']) in tried: left.append(f'{file}:{a}: ' + ('same way in as another' if m else 'no function around it')); continue
            tried.add((file, cls, m['name']))
            if cls and code.base(cls)[0] == 'ConsumerState':
                # Append new callbacks after existing plans to preserve gallery IDs.
                if m['name'] != 'build':
                    deferred.append((f'{file}:{a}', cls, m, file))
                continue
            attempt(f'{file}:{a}', cls, m, file) or cls and m['name'] == 'build' and attempt(f'{file}:{a}', cls, None, file)
    for cls, c in [(n, c) for n, them in code.twins.items() for c in them]: # screens nobody got to
        if c['kind'] == 'class' and cls not in seen and SCREEN.search(cls) and code.base(cls)[0] in ('StatelessWidget', 'StatefulWidget') and not c['abstract']:
            line = code.src[c['file']].count('\n', 0, c['start']) + 1
            attempt(f"{c['file']}:{line}", cls, None, c['file'])

    for args in deferred:
        attempt(*args)

    reference = os.getenv('SCREENWALK_REFERENCE') == 'wardline' and re.search(
        r'^name:\s*wardline\s*$', (app / 'pubspec.yaml').read_text(), re.M)
    if reference:
        shutil.copyfile(pathlib.Path(__file__).parent / 'reference/wardline.dart', app / 'test/_appgallery/wardline.dart')
        scan = 'lib/features/scan/presentation/scan_screen.dart'
        stubs.setdefault(scan, []).append(
            "void appGalleryScanFailure(Object? s) { (s as _ScanScreenState)._handleRaw('HPT-7K3M9QXA', 'NFC'); }")
        plans['+90..remoteUpdate'] = 'remoteUpdate'
        plans['+91..scanFailure'] = 'scanFailure'

    (out / 'opener_roles.json').write_text(json.dumps(roles))
    for file, lines in stubs.items():
        # Only ever added at the end, so make.sh can take exactly this off again.
        # A part of a bigger file, or one without widgets, may not know Widget.
        with (app / file).open('ab') as f:
            f.write(('\n// Added by AppGallery to this copy.\n' + '\n'.join(l.replace('Widget appGallery', 'dynamic appGallery') for l in lines) + '\n').encode())
    name = re.search(r'^name:\s*(\S+)', (app / 'pubspec.yaml').read_text(), re.M)[1]
    body = "import 'package:flutter/material.dart';\n" + ("import 'package:provider/provider.dart';\n" if maker.has_provider else '')
    if reference: body += "import 'wardline.dart';\n"
    body += ''.join(f"import 'package:{name}/{f.removeprefix('lib/')}' as {p};\n" for f, p in maker.files.items())
    body += "import 'sample.dart';\n\nfinal openers = <String, Opener>{\n" + ''.join(f"  '{k}': {v},\n" for k, v in plans.items()) + '};\n'
    (app / 'test/_appgallery/openers.dart').write_text(body)
    (out / 'openers.txt').write_text(''.join(f'{p}\n' for p in plans))
    (out / 'openers_left.txt').write_text('\n'.join(left) + '\n')
    print(f'{len(plans)} popups and screens to open straight from the code, {len(left)} without a way in')

def drop(app, out, log):
    """Takes out the openers the compiler refused. Says whether there were any."""
    bad, files = set(), {}
    for f, line in re.findall(r'((?:lib|test)/\S+?\.dart):(\d+):\d+: Error', pathlib.Path(log).read_text()):
        text = files.setdefault(f, (app / f).read_bytes().decode(errors='replace').split('\n'))
        if m := re.search(r"appGallery(?:Show|Call|Is)(\d+)|^  '\+(\d+)\.", text[int(line) - 1]): bad.add(m[1] or m[2])
    if not bad: return False
    central = app / 'test/_appgallery/openers.dart'
    for f in [central, *(app / 'lib').rglob('*.dart')]:
        text = f.read_bytes()
        if b'appGallery' in text:
            f.write_bytes(b'\n'.join(l for l in text.split(b'\n') if not ((m := re.search(rb"appGallery(?:Show|Call|Is)(\d+)\(|^  '\+(\d+)\.", l)) and (m[2] or m[1]).decode() in bad)))
    names = out / 'openers.txt'
    names.write_text('\n'.join(n for n in names.read_text().split('\n') if n and n[1:].split('.')[0] not in bad) + '\n')
    print(f'{len(bad)} of them did not compile and are left out')
    return True

if __name__ == '__main__':
    if len(sys.argv) < 3: # self-check
        assert params('int a, {required this.b, C? c = 1, super.key}') == [('a', 'int', False, True), ('b', 'this.', True, True), ('c', 'C?', True, False), ('key', 'super.', True, False)]
        assert split('Map<int, List<A>> a, void Function(B, C) b') == ['Map<int, List<A>> a', 'void Function(B, C) b']
        found = Code.members("\n  Future<void> _go(String a) async { x(); }\n  const A({this.b});\n  final c = d(1);\n  void e() => f();\n", 0)
        assert [m['name'] for m in found] == ['_go', 'A', 'e'], found
        assert mask("a('(') // )\nb") == "a(   )     \nb"
        print('self-check ok'); sys.exit()
    app, out = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
    if len(sys.argv) > 3: sys.exit(0 if drop(app, out, sys.argv[3]) else 1)
    main(app, out)
