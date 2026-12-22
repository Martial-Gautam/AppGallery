"""Schedule Flutter visits and compress each distinct PNG once per run."""
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from capture import slug


def ordered(out, routes):
    # Full already ran in discovery order. Its interaction time is a useful
    # estimate for later visits. Stable ties preserve the original order.
    def cost(route):
        name = slug(route) if route.startswith('/') else '_' + route[1:]
        try:
            record = json.loads((out / 'full' / (name + '.json')).read_text())
            seconds = record.get('seconds', 0)
            if record.get('path') == route and type(seconds) is int:
                return seconds
        except (OSError, ValueError, AttributeError):
            pass
        return 0
    return sorted(routes, key=cost, reverse=True)


def groups(out):
    # Different sizes cannot match. Only hash candidates for duplication.
    sizes = {}
    for path in out.glob('*/*.png'):
        if not path.parent.is_symlink() and not path.is_symlink() and path.is_file():
            sizes.setdefault(path.stat().st_size, []).append(path)
    for size in sorted(sizes, reverse=True):
        paths = sizes[size]
        if len(paths) == 1:
            yield paths
            continue
        by_content = {}
        for path in paths:
            digest = hashlib.sha256(path.read_bytes()).digest()
            by_content.setdefault(digest, []).append(path)
        yield from by_content.values()


def compress_group(paths):
    # Keep originals on quality rejection, a missing tool or a timeout.
    # Publish each successful replacement atomically, without hard links.
    original = paths[0]
    try:
        with tempfile.TemporaryDirectory(dir=original.parent) as tmp:
            result = Path(tmp) / 'result.png'
            run = subprocess.run(['pngquant', '--quality', '75-100', '--skip-if-larger',
                                  '--output', result, '--', original],
                                 env=dict(os.environ, OMP_NUM_THREADS='1', RAYON_NUM_THREADS='1'),
                                 stderr=subprocess.DEVNULL, timeout=60)
            if run.returncode or not 0 < result.stat().st_size < original.stat().st_size:
                return 0
            with result.open('rb') as stream, original.open('rb') as source:
                if stream.read(24) != source.read(24):
                    return 0
            for path in paths:
                staged = Path(tmp) / 'copy.png'
                shutil.copyfile(result, staged)
                staged.replace(path)
            return len(paths)
    except (OSError, subprocess.TimeoutExpired):
        return 0


def compress(out, workers):
    jobs = list(groups(out))
    count = sum(map(len, jobs))
    with ThreadPoolExecutor(max_workers=workers) as pool:
        compressed = sum(pool.map(compress_group, jobs))
    stats = dict(images=count, unique=len(jobs), compressed=compressed)
    (out / 'compression.json').write_text(json.dumps(stats))
    print(f"PNG compression: {len(jobs)} unique, {compressed} reduced out of {count}")


if __name__ == '__main__':
    command, folder, *args = sys.argv[1:]
    out = Path(folder)
    if command == 'compress':
        compress(out, int(args[0]))
    elif command == 'order':
        with (out / args[0]).open() as stream:
            for route in ordered(out, [line.rstrip('\n') for line in stream]):
                print(route)
    else:
        sys.exit('Unknown queue command')
