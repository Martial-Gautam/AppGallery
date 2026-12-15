#!/usr/bin/env python3
"""make_fixtures.py <repo> <out dir> <schema.json> <fixtures.json>

Asks an LLM (Groq, or any OpenAI-style API) once for one consistent set of
sample rows, for just the tables and functions the app asked for in the Full
run. Each reply is checked against the schema; a bad field is dropped, and the
harness fills it in. The result is saved, so later runs make no calls.

Sends to the provider: column names and types, and the code that reads them.
Never sends real data; there is none here.
"""
import collections, hashlib, json, os, pathlib, re, subprocess, sys, time, urllib.error, urllib.request

ME = 'aaaaaaaa-0000-4000-8000-000000000001'
URL = os.environ.get('LLM_URL', 'https://api.groq.com/openai/v1/chat/completions')
MODEL = os.environ.get('LLM_MODEL', 'openai/gpt-oss-120b')
SHORT = re.compile(r'^[a-z_]+-\d+$')

def real_id(v):
    """people-3 -> a fixed uuid. Short ids keep prompts small and links right."""
    if v in ('me', 'profiles-1'): return ME  # the first profile is the account
    if not isinstance(v, str) or not SHORT.match(v): return v
    h = hashlib.md5(v.encode()).hexdigest()
    return f'{h[:8]}-{h[8:12]}-4{h[13:16]}-8{h[17:20]}-{h[20:]}'

def expand(v):
    if isinstance(v, dict): return {k: expand(x) for k, x in v.items()}
    return [expand(x) for x in v] if isinstance(v, list) else real_id(v)

UUID = re.compile(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')

def check(value, kind, allowed, must):
    """Why this value cannot go in this column, or None."""
    if value is None: return 'is required' if must else None
    if allowed and value not in allowed: return f'must be one of {allowed}'
    if kind.endswith('[]'): return None if isinstance(value, list) else 'must be a list'
    if kind == 'uuid': return None if isinstance(value, str) and UUID.match(value) else 'must be a short id such as people-1, or me'
    if kind.startswith('bool'): return None if isinstance(value, bool) else 'must be true or false'
    if re.match('int|bigint|smallint|serial', kind): return None if type(value) is int else 'must be a whole number'
    if re.match('numeric|real|double|float|decimal', kind): return None if type(value) in (int, float) else 'must be a number'
    if kind.startswith('json'): return None if isinstance(value, (dict, list)) else 'must be an object or list'
    if kind.startswith(('timestamp', 'date')): return None if re.match(r'^\d{4}-\d\d-\d\d', str(value)) else 'must be an ISO date'
    return None if isinstance(value, str) else 'must be text'

def clean(table, rows, schema):
    """Rows with unknown and wrong fields dropped, and what was wrong."""
    cols, problems, out = schema['tables'][table], [], []
    for i, row in enumerate(rows if isinstance(rows, list) else []):
        if not isinstance(row, dict): continue
        row = expand(row)
        kept = {}
        for c, v in row.items():
            if c not in cols: continue
            why = check(v, cols[c], schema['allowed'].get(f'{table}.{c}'), c in schema['required'].get(table, []))
            if why: problems.append(f'{table}[{i}].{c} {why}')
            else: kept[c] = v
        out.append(kept)
    return out, problems

def orient(rows, names):
    """Turn a link round when its own sentence ("B is A's father") says so."""
    for r in rows if isinstance(rows, list) else []:
        m = re.match(r"(.+?) is (.+?)['’]s? ", str(r.get('says', ''))) if isinstance(r, dict) else None
        if m and names.get(r.get('person_id'), '?').startswith(m[1].split()[0]) \
                and names.get(r.get('related_person_id'), '?').startswith(m[2].split()[0]):
            r['person_id'], r['related_person_id'] = r['related_person_id'], r['person_id']
    return rows

# ponytail: goes by table name; ask the model per table if an app names them otherwise
TAKES_AWAY = re.compile(r'hidden|hide|block|exclu|mute')
MERGES = re.compile(r'same_|(person|people|profile|user)_links')
def keep_visible(table, rows):
    """One row in a table that takes things off the screen, so the rest shows."""
    return [] if MERGES.search(table) else rows[:1] if TAKES_AWAY.search(table) else rows

def fits(kind, what, value):
    """A function that returns a table must answer a list of rows with its columns."""
    return kind != 'table' or isinstance(value, list) and all(isinstance(r, dict) and set(what) <= set(r) for r in value)

def cut_loose_links(world, schema):
    """Empty optional links that point at a row nobody made."""
    ids = {r['id'] for rows in world.values() if isinstance(rows, list) for r in rows if isinstance(r, dict) and 'id' in r} | {ME}
    for t, rows in world.items():
        if t not in schema['tables']: continue
        for r in rows:
            for c, k in schema['tables'][t].items():
                if c != 'id' and k.startswith('uuid') and c not in schema['required'].get(t, []) and isinstance(r.get(c), str) and r[c] not in ids: r[c] = None

def ask(prompt, effort='low'):
    body = json.dumps({'model': MODEL, 'temperature': 0.4, 'reasoning_effort': effort, 'max_completion_tokens': 5000 if effort == 'medium' else 3500, 'response_format': {'type': 'json_object'},
                       'messages': [{'role': 'user', 'content': prompt}]}).encode()
    for attempt in range(6):
        req = urllib.request.Request(URL, body, {'Authorization': f"Bearer {os.environ['GROQ_API_KEY']}",
                                                'Content-Type': 'application/json', 'User-Agent': 'appgallery-spike'})
        try:
            with urllib.request.urlopen(req, timeout=120) as r:
                d = json.load(r)
                ask.tokens += d.get('usage', {}).get('total_tokens', 0); ask.calls += 1
                return json.loads(d['choices'][0]['message']['content'])
        except urllib.error.HTTPError as e:
            text = e.read().decode(errors='replace')
            if e.code == 429:
                if 'per day' in text.lower(): sys.exit('daily limit reached; saved so far, run again later')
                wait = float(e.headers.get('retry-after') or 20)
                print(f'  rate limit, waiting {wait:.0f}s'); time.sleep(min(wait + 1, 90)); continue
            if e.code == 400 and 'json' in text.lower(): continue  # malformed reply: ask again
            sys.exit(f'LLM error {e.code}: {text[:300]}')
        except (json.JSONDecodeError, TimeoutError): continue
    return {}
ask.tokens = ask.calls = 0

def snippets(repo, word, limit):
    """The Dart around each place the app uses this table or function."""
    hits = subprocess.run(['grep', '-rnE', f"['\"]{word}['\"]", 'lib', '--include=*.dart'],
                          cwd=repo, capture_output=True, text=True).stdout.splitlines()
    out = ''
    for h in hits[:3]:
        f, n, _ = h.split(':', 2); lines = (repo / f).read_text().splitlines(); n = int(n)
        out += f'// {f}\n' + '\n'.join(l for l in lines[max(0, n - 4):n + 22] if not l.strip().startswith('//')) + '\n'
    return out[:limit]

def model(repo, cols, limit=1500):
    """The fromJson that reads most of this table's columns."""
    best, text = 2, ''
    for f in (repo / 'lib').rglob('*.dart'):
        src = f.read_text()
        for m in re.finditer(r'factory \w+\.from\w+\([\s\S]*?\n  (?:\}|\);)', src):
            hit = len(set(re.findall(r"\['(\w+)'\]", m[0])) & set(cols))
            if hit > best: best, text = hit, m[0]
    return re.sub(r'\n\s*//[^\n]*', '', text)[:limit]

def main(repo, out, schema_file, target):
    repo, schema, target = pathlib.Path(repo), json.loads(pathlib.Path(schema_file).read_text()), pathlib.Path(target)
    asked = set()
    for f in pathlib.Path(out, 'full').glob('*.json'):
        for r in json.loads(f.read_text()).get('requests', []):
            m = re.match(r'(GET|POST) /rest/v1/(rpc/)?(\w+)', r)
            if m: asked.add((bool(m[2]), m[3]))
    tables, rpcs = {t for fn, t in asked if not fn and t in schema['tables']}, []
    for fn, name in sorted(asked):
        if not fn or name not in schema['reads']: continue
        kind, what = schema['functions'][name]
        if kind == 'setof' and what in schema['tables']: tables.add(what)
        elif kind == 'table' or what.startswith('json'): rpcs.append(name)
    one = lambda t: {'people': 'person'}.get(t, re.sub('ies$', 'y', t) if t.endswith('ies') else t.rstrip('s'))
    links = {t: {u for u in tables for c in schema['tables'][t] if u != t and c.endswith(f'{one(u)}_id')} for t in tables}
    # People first, then whatever the most other tables point at.
    core = [t for t in ('profiles', 'people', 'relationships') if t in tables]
    order = core + sorted(tables - set(core), key=lambda t: (-sum(t in l for l in links.values()), t))
    saved = json.loads(target.read_text()) if target.exists() else {}
    world, brief = saved.get('world', {}), saved.get('brief', {})
    def save():
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(json.dumps({**world, 'world': world, 'brief': brief}, indent=1, ensure_ascii=False))
    def known(*names):
        return '\n'.join(f'{t}: {brief[t]}' for t in dict.fromkeys([*core, *names]) if t in brief)
    rules = (f'You make sample data for screenshots of a mobile app. The signed-in account is Aarav Sharma, whose '
             f'user/profile id is profiles-1. Realistic, warm Indian family content. Today is {time.strftime("%Y-%m-%d")}; '
             'posts are from the last two weeks, events and birthdays mostly in the next two.\n'
             'Ids are short: table name, dash, number (people-1). Links use only ids that exist. Columns holding a '
             'user id use profiles ids. Where a table has people cards, one card belongs to profiles-1, and everyone else '
             'connects to that card through relationships. No loops. Nothing deleted, cancelled, blocked, hidden or '
             'expired unless the table is about that. Optional columns you have nothing for: leave out. '
             'A table that hides, blocks, excludes, merges or corrects people gets one row, about the last person '
             'in the list, so the rest stay visible. Reply with one JSON object only.')
    print(f'{len(order)} tables and {len(rpcs)} functions to fill with {MODEL}')
    rest = [t for t in order if t not in core]
    for b in [core[:1], core[1:]] + [rest[i:i + 3] for i in range(0, len(rest), 3)]:
        b = [t for t in b if t not in world]
        if not b: continue
        spec = ''
        for t in b:
            need = schema['required'].get(t, [])
            spec += f'\nTable {t}: ' + ', '.join(
                f"{c} {k.split(' ')[0]}{'!' if c in need else ''}"
                + (f" {'|'.join(schema['allowed'][f'{t}.{c}'])}" if f'{t}.{c}' in schema['allowed'] else '')
                for c, k in schema['tables'][t].items())
            spec += f"\nRead by:\n{model(repo, schema['tables'][t], 1500 if t in core else 700) or snippets(repo, t, 700)}\n"
        near = [u for t in b for u in links[t]]
        n = 10 if b[0] in core else 5
        prompt = (f'{rules}\n\nRows that exist:\n{known(*near)}\n{spec}\n(! means required.) '
                  f'Give about {n} rows for each of {b} as {{"table": [rows]}}.')
        if 'relationships' in b:
            prompt += (' Unless the code says otherwise, a row reads "related person is person\'s <type>". Add "says" to each '
                       'row, such as "Vikram is Aarav\'s father", and check it against ages and surnames. Give Aarav two '
                       'parents, a spouse, two children and a sibling, then his father\'s parents and his mother\'s parents. '
                       'Plan the family first, then write the people: every parent is 20 to 40 years older than their '
                       'child, and gender fits the type. The grandparents have no account: leave their user_id out.')
        reply, problems = ask(prompt, 'medium' if b[0] in core else 'low'), []
        for t in b:
            if 'related_person_id' in schema['tables'][t]:
                orient(reply.get(t), {f'people-{i + 1}': r.get('full_name', '') for i, r in enumerate(world.get('people', []))})
            world[t], bad = clean(t, reply.get(t), schema); problems += bad
            world[t] = keep_visible(t, world[t])
            label = [c for c in ('full_name', 'name', 'title', 'user_id', 'gender', 'date_of_birth') if c in schema['tables'][t]][:4]
            brief[t] = '; '.join(' '.join(str(r[c]) for c in ['id', *label] if r.get(c)) for r in (reply.get(t) or [])[:10] if isinstance(r, dict))
        print(' ', ', '.join(f'{t} {len(world[t])}' for t in b), f'| dropped: {problems[:4]}' if problems else '', flush=True)
        save()
    for name in rpcs:
        if f'rpc:{name}' in world: continue
        kind, what = schema['functions'][name]
        shape = f'a list of about 4 objects with {what}' if kind == 'table' else 'the JSON value the code reads'
        reply = ask(f'{rules}\n\nRows that exist:\n{known("posts", "events", "discussion_posts")}\n\nDatabase function {name} '
                    f'returns {shape}. Every row has every column.\nUsed as:\n{snippets(repo, name, 3000)}\n\nReply as {{"result": ...}}.')
        good = 'result' in reply and fits(kind, what, reply['result'])
        if good: world[f'rpc:{name}'] = expand(reply['result'])
        print('  function', name, 'ok' if good else 'wrong shape, left to the generator', flush=True); save()
    cut_loose_links(world, schema); save()
    if 'params' not in world:
        paths = [p for p in pathlib.Path(out, 'paths.txt').read_text().split('\n') if ':' in p]
        router = '\n'.join(next((g.read_text()[m.start():m.start() + 420] for g in (repo / 'lib').rglob('*router*.dart')
                  if (m := re.search(r"path: '" + re.escape(tail) + "'", g.read_text()))), '')
                  for p in paths for tail in [p if f"'{p}'" in ''.join(x.read_text() for x in (repo / 'lib').rglob('*router*.dart')) else p.split('/')[-1]])
        maps = subprocess.run(['grep', '-rn', '-A14', 'settingsPages =', 'lib'], cwd=repo, capture_output=True, text=True).stdout[:900] if 'settingsPages' in router else ''
        world['params'] = expand(ask(f'{rules}\n\nRows that exist:\n{known("events")}\n\nRouter code:\n{router}\n{maps}\n\nGive one working '
                              f'value for the parameter of each route in {paths} (to edit a person, use people-8, who has no account), as {{"route": "value"}}.'))
        print('  params', world['params']); save()
    print(f'{ask.calls} calls, {ask.tokens} tokens')

if __name__ == '__main__':
    if len(sys.argv) < 5:  # self-check
        s = {'tables': {'t': {'id': 'uuid', 'n': 'integer', 's': 'text'}}, 'allowed': {'t.s': ['a']}, 'required': {'t': ['id']}}
        rows, bad = clean('t', [{'id': ME, 'n': 'x', 's': 'b', 'zz': 1}, 'junk'], s)
        assert rows == [{'id': ME}] and len(bad) == 2, (rows, bad)
        assert expand({'a': ['me', 'people-1']})['a'][0] == ME and UUID.match(real_id('people-1'))
        turned = orient([{'person_id': 'p1', 'related_person_id': 'p2', 'says': "Vik is Ana's father"}], {'p1': 'Vik S', 'p2': 'Ana S'})
        assert len(keep_visible('hidden_people', [1, 2])) == 1 and len(keep_visible('posts', [1, 2])) == 2
        assert fits('table', {'id': 'uuid'}, [{'id': 1}]) and not fits('table', {'id': 'uuid'}, {'x': []})
        w = {'a': [{'id': '1', 'b_id': '9', 'c_id': ['1']}]}
        cut_loose_links(w, {'tables': {'a': {'id': 'uuid', 'b_id': 'uuid', 'c_id': 'uuid'}}, 'required': {}})
        assert w['a'][0] == {'id': '1', 'b_id': None, 'c_id': ['1']}
        assert turned[0]['person_id'] == 'p2'
        assert check(True, 'integer', None, False) and not check(None, 'text', None, False)
        print('self-check ok.', __doc__.split('\n')[0]); sys.exit()
    main(*sys.argv[1:5])
