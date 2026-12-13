"""Recompute the six public outputs without requiring a KVM host."""
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

here = Path(__file__).resolve().parent
root = here.parents[1]
record = json.loads((here/'run.json').read_text())
with tempfile.TemporaryDirectory() as tmp:
    subprocess.run([sys.executable, here/'stage.py', tmp, sys.argv[1]], check=True)
    def verify(worker):
        output = subprocess.check_output([sys.executable, 'worker.py'], cwd=tmp,
                    env={'PATH':os.environ['PATH'], 'ECVM_INDEX':str(worker['worker'])}, timeout=60)
        assert json.loads(output) == worker['result'], worker['worker']
    with ThreadPoolExecutor(max_workers=6) as pool:
        list(pool.map(verify, record['workers']))
    current = (root/'TASK-WINDOWS.md').read_text()
    broken = record['workers'][2]['result']['broken']
    assert len(broken) == 8
    assert all(link['target'] not in current for link in broken)
    print('Six worker reports reproduced. All eight stale references removed.')
