"""Six independent, read-only tasks on Stellar's published release."""
import hashlib
import ast
import json
import os
import pathlib
import re
import statistics
import subprocess
import sys
import tarfile
import tempfile

P = pathlib.Path
task = int(os.environ['ECVM_INDEX'])
with tarfile.open('release.tar.gz') as t:
    files = {m.name.split('/', 1)[1]: t.extractfile(m).read() for m in t if m.isfile()}

if task == 1:
    sources = [name for name in files if name.endswith('.py')]
    for name in sources:
        ast.parse(files[name], name)
    with tempfile.TemporaryDirectory() as temp:
        for name in ['test/test_pocket_harness_pair.py', 'loom-cli.py']:
            path = P(temp, name)
            path.parent.mkdir(exist_ok=True)
            path.write_bytes(files[name])
        tests = [n.name for n in ast.walk(ast.parse(files['test/test_pocket_harness_pair.py']))
                 if isinstance(n, ast.FunctionDef) and n.name.startswith('test_') and 'live_tcp' not in n.name]
        assert len(tests) == 4
        subprocess.run([sys.executable, 'test/test_pocket_harness_pair.py',
                        *['PocketHarnessPairTest.'+name for name in tests]],
                       cwd=temp, capture_output=True, check=True, timeout=30)
    print(json.dumps(dict(parsed=len(sources), tests=tests)))
elif task == 2:
    manifest = json.loads(P('manifest.json').read_text())
    hashes = {name: hashlib.sha256(data).hexdigest() for name, data in files.items()}
    assert hashes == manifest
    print(json.dumps(dict(files=len(files), sha256=hashlib.sha256(P('release.tar.gz').read_bytes()).hexdigest())))
elif task == 3:
    links = []
    for name, data in files.items():
        if name.endswith('.md'):
            for target in re.findall(r'\]\(([^)\s]+)\)', data.decode()):
                if target.startswith(('#', 'http:', 'https:', 'mailto:')):
                    continue
                path = os.path.normpath(os.path.join(os.path.dirname(name), target.split('#')[0]))
                links.append(dict(source=name, target=target, found=path in files or any(f.startswith(path.rstrip('/')+'/') for f in files)))
    print(json.dumps(dict(checked=len(links), broken=[x for x in links if not x['found']])))
elif task == 4:
    rows = [x.split('\t') for x in P('changes').read_text().splitlines()]
    print(json.dumps(dict(files=len(rows), added=sum(int(r[0]) for r in rows),
                          removed=sum(int(r[1]) for r in rows), largest=max(rows, key=lambda r:int(r[0]))[2])))
elif task == 5:
    import datetime
    steps = json.loads(P('checks.json').read_text())
    def elapsed(row):
        parse = datetime.datetime.fromisoformat
        return int((parse(row['completedAt'])-parse(row['startedAt'])).total_seconds())
    assert all(s['conclusion']=='success' for s in steps)
    slowest = max(steps,key=elapsed)
    print(json.dumps(dict(passed=len(steps), longest=slowest['name'], seconds=elapsed(slowest))))
elif task == 6:
    import math
    runs = [json.loads(line) for line in P('batches.jsonl').read_text().splitlines()]
    barrier = [json.loads(line) for line in P('barrier.jsonl').read_text().splitlines()]
    samples = sorted(ms for row in runs for ms in row['ready_ms'])
    print(json.dumps(dict(total=len(samples), p95=samples[math.ceil(len(samples)*.95)-1],
                          median=statistics.median(samples), concurrent=barrier[-1]['completed'],
                          over10=sum(ms>10000 for ms in samples))))
else:
    raise ValueError(task)
