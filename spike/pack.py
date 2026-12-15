#!/usr/bin/env python3
"""pack.py <spike dir> <app name> <version> <gallery.zip> — the run's pictures as a gallery."""
import json, pathlib, re, subprocess, sys, zipfile
here, app, version, target = pathlib.Path(sys.argv[1]), *sys.argv[2:5]
NAMES = {'full': 'Full', 'empty': 'Empty', 'loading': 'Loading', 'error': 'Error', 'offline': 'Offline', 'signedOut': 'Signed out'}
# folder: width, height, theme, text size. The first has every state, the rest Full only.
RUNS = {'out': (412, 915, 'Dark', 1), 'out_light': (412, 915, 'Light', 1), 'out_small': (360, 640, 'Dark', 1),
        'out_tablet': (800, 1280, 'Dark', 1), 'out_landscape': (915, 412, 'Dark', 1), 'out_text2': (412, 915, 'Dark', 2)}
paths = (here / 'out/paths.txt').read_text().split('\n')
slug = lambda p: 'root' if p == '/' else re.sub(r'\W+', '_', p[1:])
def title(p):
    t = re.sub(r'/:\w+', '', p).strip('/').replace('-', ' ').replace('/', ' ')
    return {'/': 'Start', '/j/:code': 'Join link', '/e/:code': 'Event link', '/m/:code': 'Member link'}.get(p, t.capitalize())
def problem(r):
    if 'failed' in r: return 'took too long or stopped'
    if r['landed'] != r['target']: return f"went to {r['landed']}" if r['landed'] else 'closed itself'
    if r['errorWidgets']: return 'showed an error box'
    if r['colors'] <= 3 and not r['texts']: return 'was blank'
pages, popups, help_, files = [], {}, [], {}
for p in paths:
    shots, bad = [], {}
    for run, (w, h, theme, text) in RUNS.items():
        for mode, state in NAMES.items():
            f = here / run / mode / f'{slug(p)}.json'
            if not f.exists(): continue
            r = json.loads(f.read_text())
            def shot(png):
                name = f'shots/{run}/{mode}/{png}'; files[name] = f.parent / png
                return dict(state=state, width=w, height=h, theme=theme, textScale=text, locale='en', file=name)
            if why := problem(r):
                if run == 'out': bad.setdefault(why, []).append(state)
                continue
            shots.append(shot(f'{slug(p)}.png'))
            for i, png in enumerate(r['popups']): popups.setdefault((p, i), []).append(shot(png))
    if shots: pages.append(dict(id=slug(p), title=title(p), route=p, group='Screens', shots=shots))
    if list(bad) == ['went to /welcome'] and bad['went to /welcome'] == ['Signed out']: bad = {}
    bad = {w: [s for s in ss if s != 'Signed out' or not shots] for w, ss in bad.items()}
    if any(bad.values()):
        help_.append(dict(screen=f'{title(p)} ({p})', reason='; '.join(f"{', '.join(ss)}: {w}" for w, ss in bad.items() if ss)))
# The page the app opens on first, then plain pages, then links and one-item pages.
landing = json.loads((here / 'out/full/root.json').read_text())['landed']
pages.sort(key=lambda s: (s['route'] != landing, ':' in s['route']))
pops = [dict(id=f'{slug(p)}_popup{i + 1}', title=f'{title(p)} popup' + (f' {i + 1}' if i else ''), route=p, group='Popups', shots=s)
        for (p, i), s in popups.items()]
assert len({s['id'] for s in pages + pops}) == len(pages + pops)
with zipfile.ZipFile(target, 'w') as z:
    z.writestr('gallery.json', json.dumps(dict(app=dict(name=app, version=version), screens=pages + pops,
               coverage=dict(rendered=len(pages), needsHelp=help_)), indent=1), zipfile.ZIP_DEFLATED)
    for name, f in files.items(): z.write(f, name)
print(f'{len(pages)} screens, {len(pops)} popups, {sum(len(s["shots"]) for s in pages + pops)} pictures, {pathlib.Path(target).stat().st_size / 1e6:.1f} MB')
for h in help_: print(' ', h['screen'], '|', h['reason'])
