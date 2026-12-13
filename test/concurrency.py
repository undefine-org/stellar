"""Hold private ECVM sessions at a barrier, sampling memory before admitting more."""
import json
import os
from pathlib import Path
import subprocess as sp
import sys
import tempfile
import time


def sample():
    raw = sp.check_output(['ssh', '-n', os.environ['STELLAR_ECVM_HOST'],
                           "awk '/MemAvailable/ {print int($2/1024)}' /proc/meminfo; "
                           "systemctl --user show ecvmd -p TasksCurrent --value"], text=True, timeout=15)
    available, tasks = map(int, raw.split())
    return dict(available_mib=available, tasks=tasks)


def trial(total, width, reserve):
    if not 1 <= total <= 500 or not 1 <= width <= 64:
        raise ValueError('Expected 1–500 total and 1–64 per workspace')
    with tempfile.TemporaryDirectory() as tmp:
        sessions = []
        baseline = sample()
        print(json.dumps(baseline), flush=True)
        live = 0
        try:
            while live < total:
                n = min(width, total - live)
                before = sample()
                cost = max(32, (baseline['available_mib'] - before['available_mib']) / max(1, live))
                if before['available_mib'] < reserve + cost * n * 1.25:
                    raise RuntimeError('Builder memory reserve reached')
                marker = Path(tmp)/str(live)
                proc = sp.Popen(['bash', 'test/live-fleet.sh', str(n), str(n)], stdout=sp.PIPE,
                                env=dict(os.environ, STELLAR_TRIAL_READY=str(marker)))
                sessions.append((marker, proc))
                end = time.monotonic() + 100
                while not marker.exists():
                    if time.monotonic() >= end or any(p.poll() is not None for _, p in sessions):
                        raise RuntimeError('Workspace did not reach barrier')
                    time.sleep(1)
                live += int(marker.read_text())
                print(json.dumps(dict(ready=live, **sample())), flush=True)
        finally:
            for marker, _ in sessions:
                Path(str(marker) + '.go').touch()
            results = [p.communicate(timeout=200)[0] for _, p in sessions]
        assert all(p.returncode == 0 for _, p in sessions)
        assert sum(json.loads(r)['guests'] for r in results) == total
        print(json.dumps(dict(completed=total, **sample())))


if __name__ == '__main__':
    trial(*map(int, sys.argv[1:]))
