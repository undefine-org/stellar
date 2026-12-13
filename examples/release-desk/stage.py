"""Stage only the pinned public source release and public measurements."""
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys

tag='11b7d5f8917d3b525bb207229a0eea07df1a491b'
dest=Path(sys.argv[1])
root=Path(__file__).resolve().parents[2]
def git(*args):
    return subprocess.check_output(['git',*args],cwd=root)
archive=Path(sys.argv[2])
assert hashlib.sha256(archive.read_bytes()).hexdigest()=='3d894a14d2265b85f43cf3821e2f552666f9100914fe460a0a68e4c08fa51371'
shutil.copyfile(archive,dest/'release.tar.gz')
for filename in ('worker.py','checks.json','batches.jsonl','barrier.jsonl'):
    shutil.copyfile(root/'examples/release-desk'/filename,dest/filename)
names=git('ls-tree','-r','--name-only',tag).decode().splitlines()
manifest={name:hashlib.sha256(git('show',tag+':'+name)).hexdigest() for name in names}
(dest/'manifest.json').write_text(json.dumps(manifest))
(dest/'changes').write_bytes(git('diff','--numstat','cab7bcf1f853b8d18321b6f75eba07ec3ebb0b54',tag))
