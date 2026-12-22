"""Compare pinned sample screenshots with the reviewed Phase 10 archives."""
import hashlib
import json
from pathlib import Path
import sys
import zipfile


def snapshot(path):
    with zipfile.ZipFile(path) as archive:
        screens = json.loads(archive.read('gallery.json'))['screens']
        result = {}
        for screen in screens:
            for shot in screen['shots']:
                name = shot['file']
                data = archive.read(name)
                # Include the mapping so swapping equal-sized variants cannot pass.
                metadata = json.dumps([screen['id'], shot], sort_keys=True).encode()
                result[name] = [hashlib.sha256(metadata + data[16:24]).hexdigest(),
                                hashlib.sha256(data).hexdigest()]
        return result


def compare(expected, current, dynamic=False):
    lost = sorted(k for k, value in expected.items() if k not in current or current[k][0] != value[0])
    changed = sorted(k for k in expected.keys() & current.keys() if expected[k][1] != current[k][1])
    return dict(missingOrRemapped=lost, changed=changed, added=sorted(current.keys() - expected.keys()),
                matched=len(expected.keys() & current.keys()) - len(changed),
                passed=not lost and (dynamic or not changed))


def verify(sample, out):
    baseline = json.loads(Path(__file__).with_name('phase10_images.json').read_text())[sample]
    result = compare(baseline, snapshot(out / 'gallery.zip'), dynamic=sample == 'Wardline')
    (out / 'comparison.json').write_text(json.dumps(result, indent=2) + '\n')
    print(f"{sample} Phase 10 PNGs: {result['matched']} identical, {len(result['changed'])} changed, "
          f"{len(result['missingOrRemapped'])} missing or remapped, {len(result['added'])} new")
    if not result['passed']:
        raise ValueError('Screenshot regression. Inspect comparison.json')
    return result


if __name__ == '__main__':
    verify(sys.argv[1], Path(sys.argv[2]))
