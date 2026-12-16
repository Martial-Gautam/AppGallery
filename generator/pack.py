#!/usr/bin/env python3
"""pack.py <out dir> <app dir> — the run's pictures as <out dir>/gallery.zip."""
import collections, hashlib, json, pathlib, re, sys, zipfile

NAMES = {'full': 'Full', 'empty': 'Empty', 'loading': 'Loading', 'error': 'Error', 'offline': 'Offline', 'signedOut': 'Signed out'}

def slug(p): return 'root' if p == '/' else re.sub(r'[^A-Za-z0-9_.-]+', '_', p[1:].replace('/', '.'))

def title(p):
    """/event/:id -> Event; /e/:code -> E link."""
    if p == '/': return 'Start'
    t = re.sub(r'/:\w+', '', p).strip('/').replace('-', ' ').replace('_', ' ').replace('/', ' ') or p.strip('/:')
    return t.capitalize() + (' link' if len(t) < 3 else '')

def words(name):
    """_MemberSheet -> Member sheet."""
    return ' '.join(re.findall(r'[A-Z]+(?![a-z])|[A-Z][a-z0-9]*|[a-z0-9]+', name)).capitalize()

def elsewhere(pop):
    """Its lines outside the file that opened it: a helper's own lines are in every sheet."""
    return [p for p in pop['places'] if p.split(':')[0] != pop['places'][0].split(':')[0]]

def problem(r):
    if 'failed' in r: return 'took too long or stopped'
    if r['landed'] != r['target']: return f"went to {r['landed']}" if r['landed'] else 'closed itself'
    s = r['shots'][0]
    if s['errorWidgets']: return 'showed an error box'
    if s['colors'] <= 3 and not r['texts']: return 'was blank'

OPENS = re.compile(r'\bshow(?:Dialog|AdaptiveDialog|ModalBottomSheet|GeneralDialog|Menu|DatePicker|DateRangePicker|TimePicker|Cupertino\w+|Search)\s*(?:<[^(]*>)?\(')

# An app's own showMySheet(builder: ...) around one of those.
HELPER = re.compile(r'^(?!Widget)\w[\w<>?, ]* (\w+)(?:<\w+>)?\(([^;{]*\{)?[^;{]*\bWidget(?:Builder)? \w+[^;{]*\)\s*(?:async\s*)?(?:\{.*?^\}|=>.*?;$)', re.M | re.S)

def call_sites(app):
    """Every place in the code that opens a popup: file -> [(first line, last line)]."""
    found = {}
    sources = {f: re.sub(r'(?<!:)//[^\n]*', '', f.read_text(errors='replace')) for f in sorted((app / 'lib').rglob('*.dart'))}
    helpers = {f: {m[1] for m in HELPER.finditer(code) if OPENS.search(m[0])} for f, code in sources.items()}
    shared = {n for names in helpers.values() for n in names if n[0] != '_'}
    for f, code in sources.items():
        names = '|'.join(shared | helpers[f])
        written = {m.start(1) for m in HELPER.finditer(code)}
        own = re.compile(rf"(?<![.\w])(?:{names})\s*(?:<[^(]*>)?\(") if names else None
        for m in [*OPENS.finditer(code), *(m for m in (own.finditer(code) if own else []) if m.start() not in written)]:
            depth, i = 1, m.end()
            while depth and i < len(code):
                depth += {'(': 1, ')': -1}.get(code[i], 0); i += 1
            found.setdefault(str(f.relative_to(app)), []).append((code.count('\n', 0, m.start()) + 1, code.count('\n', 0, i) + 1))
    return found

def main(out, app):
    paths = (out / 'paths.txt').read_text().split('\n')
    runs = [(m + t, m, t) for t in ('', '_light') for m in NAMES if (out / (m + t)).is_dir()]
    runs.sort(key=lambda r: (r[2] != '', list(NAMES).index(r[1])))
    data = {(run, p): json.loads(f.read_text()) for run, _, _ in runs for p in paths if (f := out / run / f'{slug(p)}.json').exists()}
    # Popups and screens that were opened straight from the code.
    direct = [p for p in ((out / 'openers.txt').read_text().split() if (out / 'openers.txt').exists() else [])]
    data |= {(run, p): r for run, _, _ in runs for f in (out / run).glob('_*.json') if (r := json.loads(f.read_text())).get('path') in direct for p in [r['path']]}
    digest = lambda run, s: hashlib.sha1((out / run / s['file']).read_bytes()).digest()

    # An app that looks the same in light and dark has one theme: name it by its brightness.
    good = [p for p in paths if 'shots' in data.get(('full', p), {}) and 'shots' in data.get(('full_light', p), {})]
    same = sum(digest('full', data['full', p]['shots'][0]) == digest('full_light', data['full_light', p]['shots'][0]) for p in good)
    one_theme = bool(good) and same > len(good) * 0.8
    bright = sum(data['full', p]['shots'][0]['bright'] for p in good) / len(good) if good else 0
    themes = {'': 'Light' if one_theme and bright > 0.5 else 'Dark', '_light': 'Light'}
    if one_theme: runs = [r for r in runs if not r[2]]

    # The page a signed-in person starts on.
    landing = data.get(('full', '/'), {}).get('landed') or (collections.Counter(r['home'] for (run, _), r in data.items() if run == 'full' and r.get('home')).most_common(1) or [('/',)])[0][0]

    # Where a signed-out person is sent from most pages: the sign-in page.
    door = collections.Counter(r.get('landed') for (run, _), r in data.items() if run == 'signedOut').most_common(1)
    door = door[0][0] if door else None

    pages, popups, help_, files, places, same_as = [], {}, [], {}, set(), {}
    filled = set() # (popup, run) that already has its pictures
    for p in paths + direct:
        shots, bad = [], {}
        for run, mode, t in runs:
            r = data.get((run, p))
            if r is None: continue
            def take(found):
                for s in found:
                    w, h, text = (float(x) for x in s['view'].split('x'))
                    if s['errorWidgets']: continue
                    name = f"shots/{run}/{s['file']}"; files[name] = out / run / s['file']
                    yield dict(state=NAMES[mode], width=w, height=h, theme=themes[t], textScale=text, locale='en', file=name)
            why = 'failed' in r or None if p in direct else problem(r)
            if why and p not in direct and not t and not (mode == 'signedOut' and r.get('landed') == door): bad.setdefault(why, []).append(NAMES[mode])
            if why: continue
            shots += take(r.get('shots', []))
            for pop in r['popups']:
                if p in direct:
                    if pop['shots'][0]['colors'] <= 3 and not ''.join(pop['texts']).strip() or pop['shots'][0]['errorWidgets']: continue
                    # A screen shown on its own only fills a gap.
                    if p.split('.')[1:] == p.split('.')[2:] * 2 and any(o['name'] == pop['name'] and k[0] != p for k, o in popups.items()): continue
                    # What tapping found from there counts when it is new, and a whole screen.
                    if pop['id'] != 'direct' and (p, pop['id']) not in popups and (
                        pop['page'] and not re.search('(Screen|Page|Viewer)$', pop['name'] or '') or {*pop['places'][:1], *elsewhere(pop)[:1]} <= places): continue
                places |= set(pop['places'])
                # The same sheet opened from two pages is shown once.
                key = same_as.setdefault(json.dumps([pop['name'], pop['places'][:8], elsewhere(pop)[:3]]), (p, pop['id']))
                if (key, run) in filled and key != (p, pop['id']): continue
                filled.add((key, run))
                one = popups.setdefault(key, dict(name=pop['name'], tap=pop.get('tap', ''), page=pop['page'], shots=[]))
                one['shots'] += take(pop['shots'])
        if shots: pages.append(dict(id=slug(p), title=title(p), route=p, group='Screens', shots=shots))
        # A page only for people who are signed out is complete without the rest.
        if shots and {s['state'] for s in shots} == {'Signed out'}: bad = {}
        # Signed in, a page that sends people on to the first page did its job.
        bad = {w: ss for w, ss in bad.items() if w != f'went to {landing}'}
        if bad: help_.append(dict(screen=f'{title(p)} ({p})', reason='; '.join(f"{', '.join(ss)}: {w}" for w, ss in bad.items())))
    # The page the app opens on first, then plain pages, then links and one-item pages.
    pages.sort(key=lambda s: (s['route'] != landing, ':' in s['route']))
    pops, used = [], collections.Counter()
    for (p, i), s in popups.items():
        if not s['shots']: continue
        name = words(s['name']) if s['name'] else f"{words(p.split('.')[1]) if p in direct else title(p)}: {label}" if (label := re.sub(r'\bicon \S+|[-]', '', s['tap']).strip()[:40]) else words(p.split('.')[-1]) if p in direct else f'{title(p)} popup'
        used[name] += 1
        pops.append(dict(id=f'{slug(p)}__{i}', title=name + (f' {used[name]}' if used[name] > 1 else ''), route=re.sub(r'^\+\d+\.+', '', p),
                         group='Pages without a route' if s['page'] else 'Popups', shots=s['shots']))

    sites, opened = call_sites(app), 0
    lines = collections.defaultdict(set)
    for place in places: f, n = place.rsplit(':', 1); lines[f].add(int(n))
    for f, spans in sites.items():
        closed = [a for a, b in spans if not any(a <= n <= b for n in lines[f])]
        opened += len(spans) - len(closed)
        if closed: help_.append(dict(screen=f"Popups in {f.removeprefix('lib/')}", reason=f"did not open: line{'s' if len(closed) > 1 else ''} {', '.join(map(str, closed))}"))
    total = sum(map(len, sites.values()))

    assert len({s['id'] for s in pages + pops}) == len(pages + pops)
    spec = (app / 'pubspec.yaml').read_text()
    field = lambda k: (re.search(rf'^{k}: *["\']?([^\s"\'#]+)', spec, re.M) or ['', ''])[1]
    target = out / 'gallery.zip'
    with zipfile.ZipFile(target, 'w') as z:
        z.writestr('gallery.json', json.dumps(dict(app=dict(name=field('name').replace('_', ' ').capitalize(), version=field('version').split('+')[0]),
                   screens=pages + pops, coverage=dict(rendered=len(pages), needsHelp=help_)), indent=1), zipfile.ZIP_DEFLATED)
        for name, f in files.items(): z.write(f, name)
    print(f'{len(pages)} of {len(paths)} pages, {len(pops)} popups, {opened} of {total} places that open one, '
          f'{len(files)} pictures, {target.stat().st_size / 1e6:.1f} MB')
    if one_theme: print(f'one theme only ({themes[""]}): light and dark look the same. If the app stores its own theme choice, set light-prefs.')
    if len(pages) < len(paths) / 2: sys.exit('::error::Fewer than half of the pages opened, so this gallery is not saved.')
    for h in help_: print(' ', h['screen'], '|', h['reason'])

if __name__ == '__main__':
    if len(sys.argv) < 3:  # self-check
        assert (title('/e/:code'), title('/event/:id'), title('/')) == ('E link', 'Event', 'Start')
        assert words('_MemberSheet') == 'Member sheet' and words('QRCodeDialog') == 'Qr code dialog'
        assert [bool(OPENS.search(x)) for x in ('showDialog<bool>(', 'showModalBottomSheet(', 'showWlToast(')] == [True, True, False]
        import tempfile
        with tempfile.TemporaryDirectory() as d:
            (pathlib.Path(d) / 'lib').mkdir(); (pathlib.Path(d) / 'lib/a.dart').write_text('Future<T?> mySheet<T>(BuildContext c, {required WidgetBuilder builder}) {\n  return showDialog<T>(context: c, builder: builder);\n}\nvoid a(c) async {\n  await mySheet<int>(c, builder: x);\n}\nfinal b = () => mySheet(c, builder: x);\n')
            assert call_sites(pathlib.Path(d)) == {'lib/a.dart': [(2, 2), (5, 5), (7, 7)]}, call_sites(pathlib.Path(d))
        print('self-check ok'); sys.exit()
    main(pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]))
