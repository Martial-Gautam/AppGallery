#!/usr/bin/env python3
"""pack.py <out dir> <app dir> [start epoch] [--android] — build gallery.zip and report.json."""
import collections, hashlib, json, os, pathlib, re, shutil, sys, time, zipfile
from capture import read, slug
from score import score

NAMES = {'full': 'Full', 'empty': 'Empty', 'loading': 'Loading', 'error': 'Error', 'offline': 'Offline', 'signedOut': 'Signed out'}

LIMIT = 95e6 # bytes; publish.sh refuses 99 MB

def title(p):
    """/event/:id -> Event; /e/:code -> E link."""
    if p == '/': return 'Start'
    t = re.sub(r'/:\w+', '', p).strip('/').replace('-', ' ').replace('_', ' ').replace('/', ' ') or p.strip('/:')
    return t.capitalize() + (' link' if len(t) < 3 else '')

def words(name):
    """_MemberSheet -> Member sheet."""
    return ' '.join(re.findall(r'[A-Z]+(?![a-z])|[A-Z][a-z0-9]*|[a-z0-9]+', name)).capitalize()

def readable(text):
    """Its words, without icons: an icon is a letter of an icon font, from Unicode's private area."""
    return ' '.join(re.sub(r'[\ue000-\uf8ff]', '', text).split())

def elsewhere(pop):
    """Its lines outside the file that opened it: a helper's own lines are in every sheet."""
    return [p for p in pop['places'] if p.split(':')[0] != pop['places'][0].split(':')[0]]

def problem(r):
    if 'failed' in r: return 'took too long or stopped'
    if r['landed'] != r['target']: return f"went to {r['landed']}" if r['landed'] else 'closed itself'
    s = r['shots'][0]
    if s['errorWidgets']: return 'showed an error box'
    if s['colors'] <= 3 and not r['texts']: return 'was blank'

OPENS = re.compile(r'\bshow(?:Dialog|AdaptiveDialog|ModalBottomSheet|GeneralDialog|Menu|DatePicker|DateRangePicker|TimePicker|Cupertino\w+|Search|SnackBar|MaterialBanner)\s*(?:<[^(]*>)?\(')

# An app's own showMySheet(builder: ...) around one of those.
HELPER = re.compile(r'^(?!Widget)\w[\w<>?, ]* (\w+)(?:<\w+>)?\(([^;{]*\{)?[^;{]*\bWidget(?:Builder)? \w+[^;{]*\)\s*(?:async\s*)?(?:\{.*?^\}|=>.*?;$)', re.M | re.S)

# An app's own toast: a function that puts an OverlayEntry on screen.
TOAST = re.compile(r'^\w[\w<>?, ]* (\w+)(?:<\w+>)?\(([^;{]*\{)?[^;{]*\)\s*(?:async\s*)?\{(?:(?!^\}).)*?\bOverlayEntry\s*\(.*?^\}', re.M | re.S)

def call_sites(app):
    """Every place in the code that opens a popup: file -> [(first line, last line)]."""
    found = {}
    sources = {f: re.sub(r'(?<!:)//[^\n]*', '', f.read_text(errors='replace')) for f in sorted((app / 'lib').rglob('*.dart'))}
    helpers = {f: {m[1] for m in HELPER.finditer(code) if OPENS.search(m[0])} | {m[1] for m in TOAST.finditer(code)} for f, code in sources.items()}
    shared = {n for names in helpers.values() for n in names if n[0] != '_'}
    for f, code in sources.items():
        names = '|'.join(shared | helpers[f])
        written = {m.start(1) for m in [*HELPER.finditer(code), *TOAST.finditer(code)]}
        own = re.compile(rf"(?<![.\w])(?:{names})\s*(?:<[^(]*>)?\(") if names else None
        for m in [*OPENS.finditer(code), *(m for m in (own.finditer(code) if own else []) if m.start() not in written)]:
            depth, i = 1, m.end()
            while depth and i < len(code):
                depth += {'(': 1, ')': -1}.get(code[i], 0); i += 1
            found.setdefault(str(f.relative_to(app)), []).append((code.count('\n', 0, m.start()) + 1, code.count('\n', 0, i) + 1))
    return found

def main(out, app, started=None, *, android=False):
    paths = (out / 'paths.txt').read_text().splitlines()
    if not paths: raise ValueError('No routes in paths.txt')
    runs = [(m + t, m, t) for t in ('', '_light') for m in NAMES if (out / (m + t)).is_dir()]
    runs.sort(key=lambda r: (r[2] != '', list(NAMES).index(r[1])))
    data = {(run, p): read(f, expected=p, images=True) for run, _, _ in runs for p in paths if (f := out / run / f'{slug(p)}.json').exists()}
    report = score(paths, [run for run, _, _ in runs], data)
    # Popups and screens that were opened straight from the code.
    direct = [p for p in ((out / 'openers.txt').read_text().split() if (out / 'openers.txt').exists() else [])]
    for run, _, _ in runs:
        for p in direct:
            f = out / run / f'_{slug(p)}.json'
            if f.exists(): data[run, p] = read(f, expected=p, images=True)
    digest = lambda run, s: hashlib.sha1((out / run / s['file']).read_bytes()).digest()

    # An app that looks the same in light and dark has one theme: name it by its brightness.
    good = [p for p in paths if 'shots' in data.get(('full', p), {}) and 'shots' in data.get(('full_light', p), {})]
    same = sum(digest('full', data['full', p]['shots'][0]) == digest('full_light', data['full_light', p]['shots'][0]) for p in good)
    # Fixed-time comparisons need a stable set of device configurations.
    # Similar primary pages can still have distinct popups in light mode.
    fixed_time = not android and bool(os.getenv('CAPTURE_TIME'))
    one_theme = not fixed_time and bool(good) and same > len(good) * 0.8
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
    evidence = collections.defaultdict(set)
    content = {}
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
                    theme = themes[t]
                    if android:
                        if not (w.is_integer() and h.is_integer()): raise ValueError('Android dimensions must be whole dp')
                        w, h = int(w), int(h)
                        theme = s.get('theme')
                        if theme not in ('Light', 'Dark'): raise ValueError('Missing or invalid Android shot theme')
                    yield dict(state=NAMES[mode], width=w, height=h, theme=theme, textScale=text, locale='en', file=name)
            why = 'failed' in r or None if p in direct else problem(r)
            if why and p not in direct and not t and not (mode == 'signedOut' and r.get('landed') == door): bad.setdefault(why, []).append(NAMES[mode])
            if why: continue
            shots += take(r.get('shots', []))
            for pop in r['popups']:
                if not any(not s['errorWidgets'] for s in pop['shots']): continue
                if p in direct:
                    if pop['shots'][0]['colors'] <= 3 and not ''.join(pop['texts']).strip() or pop['shots'][0]['errorWidgets']: continue
                    # A screen shown on its own only fills a gap.
                    if p.split('.')[1:] == p.split('.')[2:] * 2 and any(o['name'] == pop['name'] and k[0] != p for k, o in popups.items()): continue
                    # What tapping found from there counts when it is new, and a whole screen.
                    if pop['id'] != 'direct' and not pop.get('notice') and (p, pop['id']) not in popups and (
                        pop['page'] and not re.search('(Screen|Page|Viewer)$', pop['name'] or '') or {*pop['places'][:1], *elsewhere(pop)[:1]} <= places): continue
                sources = set(pop['places']) | set(pop.get('callers', []))
                places |= sources
                for source in sources:
                    evidence[source].add('synthetic-event' if pop.get('syntheticEvent') else 'supplemental' if p in direct else 'interaction')
                # The same sheet opened from two pages is shown once.
                identity = [pop['name'], pop['places'][:8], elsewhere(pop)[:3]]
                if not android and (not sources or pop.get('notice')):
                    identity.append(readable(' '.join(pop['texts'])))
                key = same_as.setdefault(json.dumps(identity), (p, pop['id']))
                if not android:
                    signature = (run, pop['page'], tuple(sorted(sources)), digest(run, pop['shots'][0]))
                    key = content.setdefault(signature, key)
                if (key, run) in filled and key != (p, pop['id']): continue
                filled.add((key, run))
                one = popups.setdefault(key, dict(name=pop['name'], tap=pop.get('tap', ''), page=pop['page'], notice=pop.get('notice', False),
                                                  text=next((t for t in map(readable, pop['texts']) if t), ''), shots=[]))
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
        name = s['text'][:40] if s['notice'] and s['text'] else words(s['name']) if s['name'] else f"{words(p.split('.')[1]) if p in direct else title(p)}: {label}" if (label := re.sub(r'\bicon \S+|[-]', '', s['tap']).strip()[:40]) else words(p.split('.')[-1]) if p in direct else f'{title(p)} popup'
        used[name] += 1
        pops.append(dict(id=f'{slug(p)}__{i}', title=name + (f' {used[name]}' if used[name] > 1 else ''), route=re.sub(r'^\+\d+\.+', '', p),
                         group='Notifications' if s['notice'] else 'Pages without a route' if s['page'] else 'Popups', shots=s['shots']))

    sites, opened = ({} if android else call_sites(app)), 0
    lines = collections.defaultdict(set)
    results = []
    for place in places: f, n = place.rsplit(':', 1); lines[f].add(int(n))
    for f, spans in sites.items():
        source = (app / f).read_text(errors='replace')
        code = source.splitlines()
        for a, b in spans:
            via = sorted({kind for n in lines[f] if a <= n <= b for kind in evidence[f'{f}:{n}']})
            item = dict(site=f'{f}:{a}', status='captured' if via else 'unresolved', via=via)
            if re.search(r'\b(?:nfc|Nfc|NFC)\w*', source) and re.search(r'qr_camera|mobile_scanner', source):
                item['external'] = 'NFC or camera input for live scanning'
            elif re.search(r'lastRemoteEvent|onRemoteEvent', '\n'.join(code[max(0,a-10):a])):
                item['external'] = 'remote event'
            results.append(item)
        closed = [a for a, b in spans if not any(a <= n <= b for n in lines[f])]
        opened += len(spans) - len(closed)
        if closed: help_.append(dict(screen=f"Popups in {f.removeprefix('lib/')}", reason=f"did not open: line{'s' if len(closed) > 1 else ''} {', '.join(map(str, closed))}"))
    total = sum(map(len, sites.values()))
    if not android: report['popupResults'] = results

    assert len({s['id'] for s in pages + pops}) == len(pages + pops)
    if android:
        info = json.loads((out / 'android.json').read_text())
        if not isinstance(info, dict) or not all(isinstance(info.get(k), str) for k in ('name', 'version')):
            raise ValueError('Invalid Android app metadata')
        metadata = dict(name=info['name'], version=info['version'])
        reads = {m: int(f.read_text()) for m in ('full', 'empty') if (f := out / f'{m}.reads').exists()}
        report['fixtures'] = dict(adapter='supabase' if reads else None, reads=reads,
                                  unsupported=[m for m in NAMES if m not in report['states']])
        if 'navigation' in info:
            report['navigation'] = info['navigation']
            report['navigation']['unresolved'] = len(info.get('missed', []))
            help_.extend(info.get('missed', []))
    else:
        spec = (app / 'pubspec.yaml').read_text()
        field = lambda k: (re.search(rf'^{k}: *["\']?([^\s"\'#]+)', spec, re.M) or ['', ''])[1]
        metadata = dict(name=field('name').replace('_', ' ').capitalize(), version=field('version').split('+')[0])
    target = out / 'gallery.zip'
    def write(screens):
        used = {s['file'] for x in screens for s in x['shots']}
        with zipfile.ZipFile(target, 'w') as z:
            # ZipInfo uses the ZIP epoch, independent of filesystem times and timezone.
            manifest = zipfile.ZipInfo('gallery.json') if fixed_time else 'gallery.json'
            z.writestr(manifest, json.dumps(dict(app=metadata,
                       screens=screens, coverage=dict(rendered=len(pages), needsHelp=help_)), indent=1), zipfile.ZIP_DEFLATED)
            for name in sorted(used) if fixed_time else used:
                if fixed_time:
                    with files[name].open('rb') as source, z.open(zipfile.ZipInfo(name), 'w') as dest:
                        shutil.copyfileobj(source, dest)
                else:
                    z.write(files[name], name)
        return len(used)
    pictures = write(pages + pops)
    reduced = target.stat().st_size > LIMIT
    # GitHub keeps no file over 100 MB, so a gallery that big keeps one size.
    if reduced:
        size = lambda s: (s['width'], s['height'], s['textScale'])
        first = collections.Counter(size(s) for x in pages + pops for s in x['shots']).most_common(1)[0][0]
        # A screen without that size keeps its own first size, so none goes missing.
        pictures = write([dict(x, shots=[s for s in x['shots'] if size(s) == (first if any(size(t) == first for t in x['shots']) else size(x['shots'][0]))]) for x in pages + pops])
        print('::warning::The gallery was too big for GitHub, so it has one size only. Give fewer sizes in "sizes" to keep more.')
        if target.stat().st_size > LIMIT: sys.exit('::error::The gallery is too big for GitHub even at one size. Set "sizes" to one size.')
    report.update(schemaVersion=1, rendered=len(pages), entries=len(pages) + len(pops),
                  popupSites=dict(opened=opened, total=total), pictures=pictures,
                  galleryBytes=target.stat().st_size, reducedToOneSize=reduced)
    if started is not None: report['generatorSeconds'] = int(time.time()) - started
    (out / 'report.json').write_text(json.dumps(report, indent=2) + '\n')
    print(f'{len(pages)} of {len(paths)} pages, {len(pops)} popups and notifications, {opened} of {total} places that open one, '
          f'{pictures} pictures, {target.stat().st_size / 1e6:.1f} MB')
    if one_theme: print(f'one theme only ({themes[""]}): light and dark look the same. If the app stores its own theme choice, set light-prefs.')
    for h in help_: print(' ', h['screen'], '|', h['reason'])
    if len(pages) < len(paths) / 2: sys.exit('::error::Fewer than half of the pages opened, so this gallery is not saved. The list above says what each page did instead.')

if __name__ == '__main__':
    if len(sys.argv) < 3:  # self-check
        assert (title('/e/:code'), title('/event/:id'), title('/')) == ('E link', 'Event', 'Start')
        assert words('_MemberSheet') == 'Member sheet' and words('QRCodeDialog') == 'Qr code dialog'
        assert [bool(OPENS.search(x)) for x in ('showDialog<bool>(', 'showModalBottomSheet(', 'showWlToast(')] == [True, True, False]
        import tempfile
        with tempfile.TemporaryDirectory() as d:
            (pathlib.Path(d) / 'lib').mkdir(); (pathlib.Path(d) / 'lib/a.dart').write_text('Future<T?> mySheet<T>(BuildContext c, {required WidgetBuilder builder}) {\n  return showDialog<T>(context: c, builder: builder);\n}\nvoid a(c) async {\n  await mySheet<int>(c, builder: x);\n}\nfinal b = () => mySheet(c, builder: x);\n')
            assert call_sites(pathlib.Path(d)) == {'lib/a.dart': [(2, 2), (5, 5), (7, 7)]}, call_sites(pathlib.Path(d))
        # A SnackBar and an app's own toast count as places, and a pictured one is a notification of its page.
        with tempfile.TemporaryDirectory() as d:
            app, out = pathlib.Path(d) / 'app', pathlib.Path(d) / 'out'
            (app / 'lib').mkdir(parents=True); (out / 'full').mkdir(parents=True)
            (app / 'pubspec.yaml').write_text('name: demo\nversion: 1.0.0+1\n')
            (app / 'lib/t.dart').write_text('void showToast(\n  BuildContext c, {\n  required String title,\n}) {\n  Overlay.of(c).insert(OverlayEntry(builder: (_) => Text(title)));\n}\n')
            (app / 'lib/b.dart').write_text('void b(c) {\n  ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(\'Saved\')));\n  showToast(c, title: \'Hi\');\n}\n')
            assert call_sites(app) == {'lib/b.dart': [(2, 2), (3, 3)]}, call_sites(app)
            (out / 'paths.txt').write_text('/')
            shot = lambda f: dict(view='412x915x1', file=f, colors=9, bright=0.5, errorWidgets=0, errors=[])
            for f in ('root@412x915x1.png', 'root__n1@412x915x1.png', 'root__n1@360x640x1.png'): (out / 'full' / f).write_bytes(b'png')
            (out / 'full/root.json').write_text(json.dumps(dict(path='/', landed='/', target='/', home='/', texts=['Home'], shots=[shot('root@412x915x1.png')], popups=[
                dict(id='n1', tap='Save', name=None, places=['lib/t.dart:5', 'lib/b.dart:3'], texts=['', '\ue876', 'Hi  there'], page=False, notice=True,
                     shots=[shot('root__n1@412x915x1.png'), dict(shot('root__n1@360x640x1.png'), view='360x640x1')])])))
            main(out, app)
            g = json.loads(zipfile.ZipFile(out / 'gallery.zip').read('gallery.json'))
            assert [(s['title'], s['route'], s['group']) for s in g['screens']] == [('Start', '/', 'Screens'), ('Hi there', '/', 'Notifications')], g['screens']
            assert g['coverage']['needsHelp'] == [dict(screen='Popups in b.dart', reason='did not open: line 2')], g['coverage']
            LIMIT = (out / 'gallery.zip').stat().st_size - 1  # too big: one size is kept
            # Keep the intentional size warning out of GitHub's run annotations.
            import contextlib, io
            with contextlib.redirect_stdout(io.StringIO()) as log:
                main(out, app)
            assert 'one size only' in log.getvalue()
            assert len(zipfile.ZipFile(out / 'gallery.zip').namelist()) == 3
            LIMIT = 1e9
        print('self-check ok'); sys.exit()
    try:
        main(pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), int(sys.argv[3]) if len(sys.argv) > 3 else None,
             android=sys.argv[4:] == ['--android'])
    except ValueError as error:
        sys.exit(f'::error::{error}')
