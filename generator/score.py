#!/usr/bin/env python3
"""score.py <out dir> — verdict per page and state, from what the run saved."""
import collections, json, pathlib, re, sys
out = pathlib.Path(sys.argv[1])
paths = (out / 'paths.txt').read_text().split('\n')
name = lambda p: 'root' if p == '/' else re.sub(r'[^A-Za-z0-9_.-]+', '_', p[1:].replace('/', '.'))
modes = [m for m in ['signedOut', 'empty', 'full', 'error', 'offline', 'loading'] if (out / m).is_dir()]
def verdict(r, skip=()):
    if 'failed' in r: return 'hang' if r['failed'] in (124, 137) else 'crash'
    if r['landed'] != r['target']: return 'redirect'
    s = r['shots'][0]
    if s['errorWidgets'] or (s['colors'] <= 3 and not r['texts']): return 'broken'
    return 'errors' if set(s['errors']) - set(skip) else 'ok'
# An error on more than half of a state's pages belongs to the app, not to each page.
def shared(m):
    rs = [json.loads(f.read_text()) for f in (out / m).glob('*.json') if not f.name.startswith('_')]
    n = collections.Counter(e for r in rs if r.get('shots') for e in set(r['shots'][0]['errors']))
    return {e for e, k in n.items() if k > len(rs) / 2}
v = {}
for m in modes:
    everywhere = shared(m)
    for e in everywhere: print(f'{m}, whole app: {e}')
    for p in paths:
        f = out / m / f'{name(p)}.json'
        v[m, p] = verdict(json.loads(f.read_text()), everywhere) if f.exists() else 'missing'
    print(f'{m:10}', dict(collections.Counter(v[m, p] for p in paths)))
print()
for p in paths:
    row = [v[m, p] for m in modes]
    if any(x != 'ok' for x in row): print(f'{p:24}', *(f'{x:9}' for x in row))

signed_in = [m for m in modes if m != 'signedOut']
every = [p for p in paths if all(v[m, p] in ('ok', 'errors') for m in signed_in)]
print(f'\nopen in every signed-in state: {len(every)} of {len(paths)} ({100 * len(every) // len(paths)}%)')
if {'full', 'empty'} <= set(modes):
    texts = lambda m, p: json.loads((out / m / f'{name(p)}.json').read_text()).get('texts')
    ok = [p for p in paths if v['full', p] == 'ok']
    same = [p for p in ok if texts('full', p) == texts('empty', p)]
    print(f'Full shows different content from Empty: {len(ok) - len(same)} of {len(ok)}')
    print('Full reads the same as Empty:', ' '.join(same))
