#!/usr/bin/env python3
"""sections.py <out dir> — adds the pages found by tapping whose address names a
section, such as /settings/privacy, to paths.txt. Exits 1 when there are none."""
import json, pathlib, re, sys

def sections(paths, leads):
    """Addresses of a route with a parameter, where the value is a word and not an id."""
    out = []
    for lead in sorted(leads):
        if lead in paths: continue
        for p in paths:
            if ':' not in p: continue
            m = re.fullmatch(re.sub(r':\w+', '([^/]+)', re.escape(p)), lead)
            if m and all(re.fullmatch(r'[a-z]+([-_][a-z]+)*', v) for v in m.groups()): out.append(lead); break
    return out

if __name__ == '__main__':
    if len(sys.argv) < 2:  # self-check
        assert sections(['/s/:x', '/new'], {'/s/privacy', '/s/7f3a-1', '/new', '/t/a', '/s/ER'}) == ['/s/privacy']
        print('self-check ok'); sys.exit()
    out = pathlib.Path(sys.argv[1]); paths = (out / 'paths.txt').read_text().split('\n')
    leads = {l for f in (out / 'full').glob('*.json') for l in json.loads(f.read_text()).get('leads', [])}
    found = sections(paths, leads)
    if not found: sys.exit(1)
    # They replace the route they came from.
    paths = [p for p in paths if not sections([p], found)]
    (out / 'paths.txt').write_text('\n'.join(paths + found)); print('sections found:', *found)
