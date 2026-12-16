#!/usr/bin/env python3
"""make_fixtures.py <repo> <app dir> <out dir>

Asks an LLM (Groq, or any OpenAI-style API) once for one consistent set of
sample rows, for just the tables and functions the app asked for in the Full
run. Each reply is checked against the schema; a bad field is dropped, and the
harness fills it in. The result is saved to <out dir>/fixtures.json, so later
runs only ask about what is new.

Sends to the provider: the start of the README, column names and types, and the
code that reads them. Never sends real data; there is none here.

Settings: LLM_KEY, LLM_URL, LLM_MODEL, and ABOUT, the developer's own words
about what the sample data should look like.
"""
import collections, hashlib, json, os, pathlib, re, subprocess, sys, time, urllib.error, urllib.request

ME = 'aaaaaaaa-0000-4000-8000-000000000001'
URL = os.environ.get('LLM_URL', 'https://api.groq.com/openai/v1/chat/completions')
# The next model takes over when one's free amount for the day is used up.
MODELS = os.environ.get('LLM_MODEL', 'openai/gpt-oss-120b openai/gpt-oss-20b').split()
SHORT = re.compile(r'^[a-z_]+-\d+$')

ACCOUNT = 'profiles'  # the table with one row per login

def real_id(v):
    """people-3 -> a fixed uuid. Short ids keep prompts small and links right."""
    if v in ('me', f'{ACCOUNT}-1'): return ME  # the first profile is the account
    if not isinstance(v, str) or not SHORT.match(v): return v
    h = hashlib.md5(v.encode()).hexdigest()
    return f'{h[:8]}-{h[8:12]}-4{h[13:16]}-8{h[17:20]}-{h[20:]}'

def expand(v, cols=None):
    """Short ids made real. A column that is known not to be a uuid is left alone."""
    if isinstance(v, dict): return {k: x if not (cols or {}).get(k, 'uuid').startswith(('uuid', 'json')) else expand(x) for k, x in v.items()}
    return [expand(x) for x in v] if isinstance(v, list) else real_id(v)

UUID = re.compile(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')

def check(value, kind, allowed, must, pattern=None):
    """Why this value cannot go in this column, or None."""
    if value is None: return 'is required' if must else None
    if allowed and value not in allowed: return f'must be one of {allowed}'
    if pattern and not re.search(pattern, str(value)): return f'must match {pattern}'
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
        row = expand(row, cols)
        kept = {}
        for c, v in row.items():
            if c not in cols: continue
            why = check(v, cols[c], schema['allowed'].get(f'{table}.{c}'), c in schema['required'].get(table, []), schema['patterns'].get(f'{table}.{c}'))
            if why: problems.append(f'{table}[{i}].{c} {why}')
            else: kept[c] = v
        out.append(kept)
    return out, problems

def orient(rows, names, first, second):
    """Turn a link round when its own sentence ("B is A's father") says so."""
    for r in rows if isinstance(rows, list) else []:
        m = re.match(r"(.+?) is (.+?)['’]s? ", str(r.get('says', ''))) if isinstance(r, dict) else None
        if m and names.get(r.get(first), '?').startswith(m[1].split()[0]) \
                and names.get(r.get(second), '?').startswith(m[2].split()[0]):
            r[first], r[second] = r[second], r[first]
    return rows

def joins(table, schema):
    """The two columns that make each row of this table a link between two rows
    of one other table, such as two people, and that table; or None."""
    to = collections.defaultdict(list)
    for c in schema['tables'][table]:
        u = schema['refs'].get(f'{table}.{c}')
        if u and u not in (table, 'users', ACCOUNT): to[u].append(c)
    typed = any(re.search('type|kind|relation', c) and c not in sum(to.values(), []) for c in schema['tables'][table])
    two = [(u, c[:2]) for u, c in to.items() if len(c) == 2]
    return two[0] if two and typed and not MERGES.search(table) and not TAKES_AWAY.search(table) else None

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
    ids = {r[schema['keys'].get(t, 'id')] for t, rows in world.items() if isinstance(rows, list) for r in rows if isinstance(r, dict) and schema['keys'].get(t, 'id') in r} | {ME}
    for t, rows in world.items():
        if t not in schema['tables']: continue
        for r in rows:
            for c, k in schema['tables'][t].items():
                linked = k.startswith('uuid') or schema['refs'].get(f'{t}.{c}') in world
                if c != schema['keys'].get(t, 'id') and linked and c not in schema['required'].get(t, []) and isinstance(r.get(c), str) and r[c] not in ids: r[c] = None

def ask(prompt, effort='low'):
    body = lambda: json.dumps({'model': MODELS[0], 'temperature': 0.4, 'reasoning_effort': effort, 'max_completion_tokens': 5000 if effort == 'medium' else 3500, 'response_format': {'type': 'json_object'},
                       'messages': [{'role': 'user', 'content': prompt}]}).encode()
    for attempt in range(6):
        req = urllib.request.Request(URL, body(), {'Authorization': f"Bearer {os.environ['LLM_KEY']}",
                                                'Content-Type': 'application/json', 'User-Agent': 'appgallery'})
        try:
            with urllib.request.urlopen(req, timeout=120) as r:
                d = json.load(r)
                ask.tokens += d.get('usage', {}).get('total_tokens', 0); ask.calls += 1
                return json.loads(d['choices'][0]['message']['content'])
        except urllib.error.HTTPError as e:
            text = e.read().decode(errors='replace')
            if e.code == 429:
                if 'per day' in text.lower():
                    if len(MODELS) == 1: sys.exit('daily limit reached; saved so far, run again later')
                    print(f'  {MODELS.pop(0)} is used up for today, going on with {MODELS[0]}'); continue
                wait = float(e.headers.get('retry-after') or 20)
                print(f'  rate limit, waiting {wait:.0f}s'); time.sleep(min(wait + 1, 90)); continue
            if e.code == 400 and 'json' in text.lower(): continue  # malformed reply: ask again
            sys.exit(f'LLM error {e.code}: {text[:300]}')
        except (json.JSONDecodeError, TimeoutError): continue
        except OSError as e: # no connection for a moment
            print(f'  {e}, trying again'); time.sleep(10 * (attempt + 1))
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

def definition(repo, name):
    """Where the code says what this name stands for."""
    return subprocess.run(['grep', '-rnhE', '-A14', rf'\b{name} *=[^=]', 'lib', '--include=*.dart'], cwd=repo, capture_output=True, text=True).stdout[:700]

def main(root, repo, out):
    global ACCOUNT
    root, repo, out = map(pathlib.Path, (root, repo, out))
    schema, target = json.loads((out / 'schema.json').read_text()), out / 'fixtures.json'
    ACCOUNT, about = schema['account'] or 'profiles', os.environ.get('ABOUT', '').strip()
    asked = set()
    for f in (out / 'full').glob('*.json'):
        for r in json.loads(f.read_text()).get('requests', []):
            m = re.match(r'(GET|POST) /rest/v1/(rpc/)?(\w+)', r)
            if m: asked.add((bool(m[2]), m[3]))
    tables, rpcs = {t for fn, t in asked if not fn and t in schema['tables']}, []
    for fn, name in sorted(asked):
        if not fn or name not in schema['reads']: continue
        kind, what = schema['functions'][name]
        if isinstance(what, str) and what in schema['tables']: tables.add(what)
        elif kind == 'table' or what.startswith('json'): rpcs.append(name)
    if ACCOUNT in schema['tables'] and asked: tables.add(ACCOUNT)
    links = {t: {u for c in schema['tables'][t] if (u := {'users': ACCOUNT}.get(schema['refs'].get(f'{t}.{c}'), schema['refs'].get(f'{t}.{c}'))) in tables and u != t} for t in tables}
    # The account first, then a table and its links to itself (people and how
    # they are related) together, then whatever the most other tables point at.
    weight = lambda t: (-sum(t in l for l in links.values()), t)
    pair = min(((j[0], t, j[1]) for t in tables if (j := joins(t, schema)) and j[0] in tables), key=lambda p: weight(p[0]), default=None)
    first = [t for t in (ACCOUNT,) if t in tables]
    lead = [t for t in pair[:2]] if pair else []
    rest = sorted(tables - set(first + lead), key=weight)
    saved = json.loads(target.read_text()) if target.exists() else {}
    world, brief = saved.get('rows', {}), saved.get('brief', {})
    def save():
        target.write_text(json.dumps({'rows': world, 'brief': brief}, indent=1, ensure_ascii=False))
    if '_account' not in world or 'scene' not in brief:
        readme = next((p.read_text(errors='replace')[:2500] for d in (repo, root) for p in sorted(d.glob('[Rr][Ee][Aa][Dd][Mm][Ee]*'))), '')
        reply = ask(f'A Flutter app. Its name and description:\n{(repo / "pubspec.yaml").read_text()[:300]}\n\nREADME:\n{readme}\n\n'
                    f'Its tables: {", ".join(sorted(tables))}\n\n' + (f'Its developer says: {about}\n\n' if about else '') +
                    'For sample data in its screenshots, reply with JSON {"scene": "two sentences: what the app is for, and the people, place '
                    'and mood the sample data should show", "name": "full name of the made-up signed-in person", "email": "theirs, at example.com"}.')
        brief['scene'] = str(reply.get('scene', '')); save()
        world['_account'] = {'name': str(reply.get('name') or 'Alex Morgan'), 'email': str(reply.get('email') or 'alex@example.com')}
    who = world['_account']['name']
    print('scene:', brief['scene'], '| signed in:', who)
    def known(*names):
        return '\n'.join(f'{t}: {brief[t]}' for t in dict.fromkeys([*first, *lead, *names]) if t in brief)
    rules = (f'You make sample data for screenshots of a mobile app. {brief["scene"]} The signed-in account is {who}, whose '
             f'{ACCOUNT} id is {ACCOUNT}-1 and who has the role that may see the most. Realistic content. Today is {time.strftime("%Y-%m-%d")}; '
             'things that happened are from the last two weeks, things to come mostly in the next two.\n'
             'Ids are short: table name, dash, number (posts-1), unless the column asks for another form. Links use only ids that '
             f'exist. Columns holding a user id use {ACCOUNT} ids. No loops. Nothing deleted, cancelled, blocked, hidden or '
             'expired unless the table is about that. Optional columns you have nothing for: leave out. '
             'Columns for a photo, image or cover hold a path such as sample/1.jpg in most rows. '
             'A table that hides, blocks, excludes, merges or corrects things gets one row, about the last one in the list, so '
             f'the rest stay visible. {about} Reply with one JSON object only.')
    todo = [b for b in [first, lead] + [rest[i:i + 3] for i in range(0, len(rest), 3)] if any(t not in world for t in b)]
    print(f'{sum(t not in world for b in todo for t in b)} tables and {sum(f"rpc:{n}" not in world for n in rpcs)} functions to fill with {MODELS[0]}')
    for b in todo:
        b, main_one = [t for t in b if t not in world], b[0] in first + lead
        spec = ''
        for t in b:
            def column(c, k):
                key = f'{t}.{c}'; to = schema['refs'].get(key); to = ACCOUNT if to == 'users' else to
                return (f"{c} {k.split(' ')[0]}{'!' if c in schema['required'].get(t, []) else ''}"
                        + (f" {'|'.join(schema['allowed'][key])}" if key in schema['allowed'] else '')
                        + (f" like {schema['patterns'][key]}" if key in schema['patterns'] else '')
                        + (f' -> {to}' if to in schema['tables'] else ''))
            spec += f'\nTable {t}: ' + ', '.join(column(c, k) for c, k in schema['tables'][t].items())
            spec += f"\nRead by:\n{model(repo, schema['tables'][t], 1500 if main_one else 700) or snippets(repo, t, 700)}\n"
        near = [u for t in b for u in links[t]]
        prompt = (f'{rules}\n\nRows that exist:\n{known(*near)}\n{spec}\n(! means required, -> means it holds an id of that table.) '
                  f'Give about {10 if main_one else 5} rows for each of {b} as {{"table": [rows]}}.')
        if pair and pair[1] in b:
            prompt += (f' Each {pair[1]} row links two {pair[0]} rows; unless the code says otherwise it reads "{pair[2][1]} is {pair[2][0]}\'s <type>". '
                       f'Add "says" to each, such as "Vikram is Aarav\'s father", and check it makes sense for those two. '
                       f'Plan who and what is linked first, then write the {pair[0]}.')
        reply, problems = ask(prompt, 'medium' if main_one else 'low'), []
        for t in b:
            if pair and t == pair[1]:
                orient(reply.get(t), {f'{pair[0]}-{i + 1}': str(r.get('full_name') or r.get('name') or r.get('title') or '?')
                                      for i, r in enumerate(world.get(pair[0], []))}, *pair[2])
            world[t], bad = clean(t, reply.get(t), schema); problems += bad
            world[t] = keep_visible(t, world[t])
            key = schema['keys'].get(t, 'id')
            label = [c for c in schema['tables'][t] if c != key and re.search('name|title|user_id|gender|birth|role|kind', c)][:4]
            brief[t] = '; '.join(' '.join(str(r[c]) for c in [key, *label] if r.get(c)) for r in (reply.get(t) if isinstance(reply.get(t), list) else [])[:12] if isinstance(r, dict))
        print(' ', ', '.join(f'{t} {len(world[t])}' for t in b), f'| dropped: {problems[:4]}' if problems else '', flush=True)
        save()
    for name in rpcs:
        if f'rpc:{name}' in world: continue
        kind, what = schema['functions'][name]
        shape = f'a list of about 4 objects with {what}' if kind == 'table' else 'the JSON value the code reads'
        near = [t for t in rest if t in snippets(repo, name, 3000)][:3] or rest[:3]
        reply = ask(f'{rules}\n\nRows that exist:\n{known(*near)}\n\nDatabase function {name} '
                    f'returns {shape}. Every row has every column.\nUsed as:\n{snippets(repo, name, 3000)}\n\nReply as {{"result": ...}}.')
        good = 'result' in reply and fits(kind, what, reply['result'])
        world[f'rpc:{name}'] = expand(reply['result']) if good else None
        if not good: del world[f'rpc:{name}']
        print('  function', name, 'ok' if good else 'wrong shape, left to the generator', flush=True); save()
    cut_loose_links(world, schema); save()
    if not world.get('_params'):
        paths = [p for p in (out / 'paths.txt').read_text().split('\n') if ':' in p]
        routers = [s for f in sorted((repo / 'lib').rglob('*.dart')) if 'GoRoute(' in (s := f.read_text())]
        def route(p):
            for tail in (p, p.split('/', 2)[-1], '/'.join(p.split('/')[-2:]), p.split('/')[-1]):
                for s in routers:
                    if (i := s.find(f"'{tail}'")) >= 0: return s[i:i + 420]
            return ''
        code = {p: route(p) for p in paths}
        maps = '\n'.join(definition(repo, n) for n in sorted(set(re.findall(r'\b([a-z]\w+)\[', ' '.join(code.values()))) - {'pathParameters', 'queryParameters'})[:3])
        reply = ask(f'{rules}\n\nRows that exist:\n{known(*rest)[:5000]}\n\nRouter code:\n' + '\n'.join(f'{p}:\n{c}' for p, c in code.items()) +
                    f'\n{maps}\n\nFor each route in {paths} give the address to open, with a working value for each parameter, and the '
                    'query its page reads, if any, as {"route": "/address"}.') if paths else {}
        given = world['_params'] = addresses(paths, reply)
        for p in paths: # one the model left out is filled from the rows alone
            a = given.get(p) or re.sub(r':\w+', ME, p)
            if (b := right_row(a, code[p], world)) != a: given[p] = b
        if paths and not world['_params']: print('  no usable address in:', str(reply)[:300])
        print('  addresses', world['_params']); save()
    print(f'{ask.calls} calls, {ask.tokens} tokens')

def right_row(address, code, world):
    """A page built with "personId: id" gets the id of a row of people, whatever the model said."""
    for name in re.findall(r"(\w+)Id:\s*(?:id\b|state\.pathParameters)", code)[:1]:
        ones = {name.lower(), name.lower() + 's', name.lower()[:-1] + 'ies'} | ({'people'} if name == 'person' else set())
        ids = [r['id'] for t in world if t in ones for r in world[t] if r.get('id')]
        path, mark, query = address.partition('?')
        was = next((x for x in path.split('/') if UUID.match(x)), None)
        if ids and was and was not in ids: return path.replace(was, ids[min(1, len(ids) - 1)]) + mark + query
    return address

def addresses(paths, reply):
    """The replies that really are an address of their route, ids made real."""
    def strings(x):
        if isinstance(x, str): yield x
        for y in x.values() if isinstance(x, dict) else x if isinstance(x, list) else (): yield from strings(y)
    out, spare = {}, list(strings(reply)) # some models answer with a list instead
    plain = [a for a in spare if a in paths]
    for p in paths:
        fit = re.compile(re.sub(r':\w+', r'[^/:]+', re.escape(p)))
        path, _, query = next((a for a in [str(reply.get(p, '')), *spare] if a not in plain and fit.fullmatch(a.partition('?')[0])), '').partition('?')
        if not re.fullmatch(re.sub(r':\w+', r'[^/:]+', re.escape(p)), path): continue
        path = '/'.join(str(real_id(x)) for x in path.split('/'))
        query = '&'.join('='.join(str(real_id(x)) for x in q.split('=')) for q in query.split('&')) if query else ''
        out[p] = path + ('?' + query if query else '')
    return out

if __name__ == '__main__':
    if len(sys.argv) < 4:  # self-check
        s = {'tables': {'t': {'id': 'uuid', 'n': 'integer', 's': 'text'}}, 'allowed': {'t.s': ['a']}, 'required': {'t': ['id']}, 'patterns': {}}
        rows, bad = clean('t', [{'id': ME, 'n': 'x', 's': 'b', 'zz': 1}, 'junk'], s)
        assert rows == [{'id': ME}] and len(bad) == 2, (rows, bad)
        assert expand({'a': ['me', 'people-1']})['a'][0] == ME and UUID.match(real_id('people-1'))
        turned = orient([{'person_id': 'p1', 'related_person_id': 'p2', 'says': "Vik is Ana's father"}], {'p1': 'Vik S', 'p2': 'Ana S'}, 'person_id', 'related_person_id')
        assert len(keep_visible('hidden_people', [1, 2])) == 1 and len(keep_visible('posts', [1, 2])) == 2
        assert fits('table', {'id': 'uuid'}, [{'id': 1}]) and not fits('table', {'id': 'uuid'}, {'x': []})
        w = {'a': [{'id': '1', 'b_id': '9', 'c_id': ['1']}]}
        cut_loose_links(w, {'tables': {'a': {'id': 'uuid', 'b_id': 'uuid', 'c_id': 'uuid'}}, 'required': {}, 'keys': {}, 'refs': {}})
        assert w['a'][0] == {'id': '1', 'b_id': None, 'c_id': ['1']}
        assert turned[0]['person_id'] == 'p2'
        assert addresses(['/a/:id/b', '/c/:x'], {'/a/:id/b': '/a/7/b?to=ER', '/c/:x': 'junk'}) == {'/a/:id/b': '/a/7/b?to=ER'}
        assert addresses(['/a/:id', '/b/:id'], {'routes': [{'path': '/b/7'}, {'path': '/a/:id'}]}) == {'/b/:id': '/b/7'}
        assert right_row(f'/edit/{ME}?a=1', "return Edit(personId: id);", {'people': [{'id': 'p1'}, {'id': 'p2'}]}) == '/edit/p2?a=1'
        assert check('x', 'text', None, False, '^[A-Z]+$') and expand({'code': 'ward-1'}, {'code': 'text'}) == {'code': 'ward-1'}
        j = {'tables': {'links': {'a_id': 'uuid', 'b_id': 'uuid', 'type': 'text'}}, 'refs': {'links.a_id': 'people', 'links.b_id': 'people'}}
        assert joins('links', j) == ('people', ['a_id', 'b_id'])
        assert check(True, 'integer', None, False) and not check(None, 'text', None, False)
        print('self-check ok.', __doc__.split('\n')[0]); sys.exit()
    main(*sys.argv[1:4])
