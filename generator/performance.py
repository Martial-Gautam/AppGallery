"""Linux capture measurements. Only aggregate numbers go in report.json."""
import json
import os
from pathlib import Path
import resource
import subprocess
import sys
import time


def measure(out, stage, command):
    start = time.monotonic()
    result = subprocess.run(command)
    rss = resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss
    # One append per process. Never record worker arguments or app data.
    with (out / 'workers.tsv').open('a') as stream:
        stream.write(f'{stage}\t{time.monotonic()-start:.3f}\t{rss}\n')
    return result.returncode if result.returncode >= 0 else 128 - result.returncode


def samples(out):
    log = out / 'workers.tsv'
    if log.exists():
        for line in log.read_text().splitlines():
            stage, seconds, rss = line.split()
            yield stage, float(seconds), int(rss)


def capacity():
    cpus = len(os.sched_getaffinity(0))
    available = next(int(line.split()[1]) for line in Path('/proc/meminfo').read_text().splitlines()
                     if line.startswith('MemAvailable:'))
    group = Path('/sys/fs/cgroup')
    if (group / 'cpu.max').exists():
        quota, period = (group / 'cpu.max').read_text().split()
        if quota != 'max':
            cpus = min(cpus, max(1, int(quota) // int(period)))
    if (group / 'memory.max').exists():
        limit = (group / 'memory.max').read_text().strip()
        if limit != 'max':
            free = int(limit) - int((group / 'memory.current').read_text())
            available = min(available, max(0, free // 1024))
    return cpus, available


def budget(requested, cpus, free_kib, peak_kib):
    # Reserve 25% for the OS and use at least 512 MiB per Flutter worker.
    memory = free_kib * 3 // 4 // max(512 * 1024, peak_kib)
    return max(1, min(requested, cpus, memory))


def workers(out, requested, android=False):
    cpus, available = capacity()
    peak = max((rss for name, _, rss in samples(out) if name in ('discovery', 'capture') or name.startswith('retry')), default=0)
    return budget(requested, cpus, available, 1024 * 1024 if android else peak)


def finish(out, started, parallel):
    report = out / 'report.json'
    data = json.loads(report.read_text())
    stages = {}
    reasons = {}
    elapsed = {}
    for name, seconds, rss in samples(out):
        if name.startswith('elapsed-'):
            key = name.removeprefix('elapsed-')
            elapsed[key] = elapsed.get(key, 0) + seconds
            continue
        if name.startswith('retry-'):
            reason = name.removeprefix('retry-')
            reasons[reason] = reasons.get(reason, 0) + 1
            name = 'retry'
        stage = stages.setdefault(name, dict(calls=0, workerSeconds=0, peakRssKiB=0))
        stage['calls'] += 1
        stage['workerSeconds'] = round(stage['workerSeconds'] + seconds, 3)
        stage['peakRssKiB'] = max(stage['peakRssKiB'], rss)
    data['generatorSeconds'] = max(1, int(time.time()) - started)
    data['performance'] = dict(mode=os.getenv('CAPTURE_MODE', 'full'), reused=False,
        dependencyCache=os.getenv('DEPENDENCY_CACHE', 'unmanaged'), parallel=parallel,
        retries=stages.get('retry', {}).get('calls', 0), retryReasons=reasons, stages=stages, elapsedSeconds=elapsed)
    if (out / 'compression.json').exists():
        data['performance']['compression'] = json.loads((out / 'compression.json').read_text())
    if (out / 'selective.json').exists():
        data['performance']['selective'] = json.loads((out / 'selective.json').read_text())
    report.write_text(json.dumps(data, indent=2) + '\n')
    print('Performance:', json.dumps(data['performance']))


if __name__ == '__main__':
    op, directory, *args = sys.argv[1:]
    out = Path(directory)
    if op == 'measure':
        sys.exit(measure(out, args[0], args[1:]))
    elif op == 'workers':
        print(workers(out, int(args[0]), len(args) > 1))
    elif op == 'finish':
        finish(out, int(args[0]), int(args[1]))
    else:
        sys.exit('Unknown performance command')
