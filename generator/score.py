#!/usr/bin/env python3
"""score.py <out dir> — verdict per page and state, from what the run saved."""
import collections
import pathlib
import sys

from capture import read, slug


def verdict(r, skip=()):
    if 'failed' in r: return 'hang' if r['failed'] in (124, 137) else 'crash'
    if r['landed'] != r['target']: return 'redirect'
    s = r['shots'][0]
    if s['errorWidgets'] or (s['colors'] <= 3 and not r['texts']): return 'broken'
    return 'errors' if set(s['errors']) - set(skip) else 'ok'


def score(paths, modes, data):
    states, results = {}, {}
    for mode in modes:
        rows = {p: data[mode, p] for p in paths if (mode, p) in data}
        # An error on more than half the pages belongs to the whole app.
        counts = collections.Counter(e for r in rows.values() if r.get('shots') for e in set(r['shots'][0]['errors']))
        shared = {e for e, n in counts.items() if n > len(rows) / 2}
        for error in shared: print(f'{mode}, whole app: {error}')
        results[mode] = {p: verdict(rows[p], shared) if p in rows else 'missing' for p in paths}
        totals = dict(collections.Counter(results[mode].values()))
        states[mode] = dict(verdicts=totals, sharedErrors=len(shared),
                            partial=sum(r.get('done') is False for r in rows.values()),
                            tapSeconds=sum(r.get('seconds', 0) for r in rows.values()))
        print(f'{mode:10}', totals)
    for p in paths:
        row = [results[m][p] for m in modes]
        if any(x != 'ok' for x in row): print(f'{p:24}', *(f'{x:9}' for x in row))

    signed_in = [m for m in modes if m != 'signedOut' and not m.endswith('_light')]
    every = sum(all(results[m][p] in ('ok', 'errors') for m in signed_in) for p in paths) if signed_in else 0
    print(f'\nopen in every signed-in state: {every} of {len(paths)} ({100 * every // len(paths)}%)')
    summary = dict(routes=len(paths), states=states, openInAllSignedInStates=every)
    if {'full', 'empty'} <= results.keys():
        ok = [p for p in paths if results['full'][p] == results['empty'][p] == 'ok']
        same = [p for p in ok if data['full', p]['texts'] == data['empty', p]['texts']]
        summary['fullVsEmpty'] = dict(comparable=len(ok), sameText=len(same))
        print(f'Full shows different content from Empty: {len(ok) - len(same)} of {len(ok)}')
        print('Full reads the same as Empty:', ' '.join(same))
    return summary


if __name__ == '__main__':
    out = pathlib.Path(sys.argv[1])
    paths = (out / 'paths.txt').read_text().splitlines()
    modes = [m for m in ['signedOut', 'empty', 'full', 'error', 'offline', 'loading', 'full_light'] if (out / m).is_dir()]
    if not paths: sys.exit('::error::No routes in paths.txt')
    try:
        score(paths, modes, {(m, p): read(f, expected=p) for m in modes for p in paths
                             if (f := out / m / f'{slug(p)}.json').exists()})
    except ValueError as error:
        sys.exit(f'::error::{error}')
