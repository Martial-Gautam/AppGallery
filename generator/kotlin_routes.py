"""Recognize isolated Compose destination files with a single direct caller."""
import re

CALL = re.compile(r'\bcomposable\s*\(\s*(?:route\s*=\s*)?"([a-z0-9_-]+)(?:/\{\w+\})?"\s*\)\s*\{\s*([A-Z]\w*Screen)\s*\(\s*\)\s*\}')
SCREEN = re.compile(r'@Composable\s+(?:internal\s+|public\s+)?fun\s+([A-Z]\w*Screen)\s*\(\s*\)\s*\{')
HEADER = re.compile(r'\s*(?:(?:package|import)\s+[\w.*]+\s*)*')


def discover(app):
    files = {f: f.read_text() for f in app.rglob('*.kt')
             if not {'.gradle', 'build', '.git'}.intersection(f.relative_to(app).parts)}
    result = {}
    for file, text in files.items():
        if not re.fullmatch(r'(?:[\w-]+/)*src/main/(?:java|kotlin)/(?:[\w-]+/)*[\w-]+Screen\.kt',
                            str(file.relative_to(app))):
            continue
        package = re.match(r'\s*package\s+([\w.]+)', text)
        screen = SCREEN.match(text, HEADER.match(text).end())
        if not package or not screen or screen[1] != file.stem:
            continue
        # Restrict discovery to one simple declaration. Reject extra top-level
        # code and syntax that could hide a second definition.
        body = text[screen.end():].strip()
        if not body.endswith('}') or any(s in body[:-1] for s in ('{', '}', '/*', '//', 'fun ', 'class ')):
            continue
        symbol = re.compile(r'\b' + file.stem + r'\b')
        uses = [(source, m.start()) for source in files.values() for m in symbol.finditer(source)]
        if len(uses) != 2:
            continue
        for source, offset in uses:
            if source == text or '/*' in source or '"""' in source:
                continue
            caller = re.match(r'\s*package\s+([\w.]+)', source)
            if not caller or caller[1] != package[1]:
                continue
            for call in CALL.finditer(source):
                if call.start(2) != offset or '//' in source[source.rfind('\n', 0, call.start())+1:call.start()]:
                    continue
                if call[1] in ('root', 'home') or re.search(r'startDestination\s*=\s*"' + call[1] + '"', source):
                    continue
                result[str(file.relative_to(app))] = ['/' + call[1]]
    return result
