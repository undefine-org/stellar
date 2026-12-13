"""Resolve a checkout and materialize only the explicitly admitted inputs."""

import hashlib
import json
import os
from pathlib import Path
import re
import subprocess as sp


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(data):
    if not isinstance(data, bytes):
        data = json.dumps(data, sort_keys=True, separators=(",", ":")).encode()
    return hashlib.sha256(data).hexdigest()


def git(root, *args, data=None):
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    env.update(
        GIT_CONFIG_NOSYSTEM="1",
        GIT_CONFIG_GLOBAL="/dev/null",
        GIT_NO_REPLACE_OBJECTS="1",
        GIT_NO_LAZY_FETCH="1",
    )
    result = sp.run(
        [
            "git",
            "--no-pager",
            "--no-optional-locks",
            "-c",
            "core.fsmonitor=false",
            "-c",
            "core.hooksPath=/dev/null",
            *args,
        ],
        cwd=root,
        input=data,
        stdout=sp.PIPE,
        stderr=sp.PIPE,
        timeout=30,
        env=env,
    )
    require(not result.returncode, "Open a Git project with a commit and locally available files.")
    return result.stdout


def root_of(directory):
    return Path(git(directory, "rev-parse", "--show-toplevel").decode().rstrip("\n")).resolve()


def head(root):
    return git(root, "rev-parse", "--verify", "HEAD^{commit}").decode().strip()


def discover(directory):
    root = root_of(directory)
    rev = head(root)
    files = git(root, "ls-tree", "-r", "--name-only", "-z", rev).decode().split("\0")
    markers = [
        "Cargo.toml",
        "package.json",
        "flake.nix",
        "pyproject.toml",
        "go.mod",
        "Makefile",
        "PROJECT.org",
    ]
    # Inspect committed guide as plain text, never resolve Org includes.
    guide = ""
    if "PROJECT.org" in files:
        size = int(git(root, "cat-file", "-s", rev + ":PROJECT.org"))
        if size <= 32768:
            guide = git(root, "cat-file", "blob", rev + ":PROJECT.org").decode(errors="replace")
    dirty = git(root, "status", "--porcelain", "-z", "--no-renames", "--ignore-submodules=all")
    return dict(
        root=str(root),
        project=root.name,
        head=rev,
        guide=guide,
        sources=[s for s in files if s in markers or s.startswith(".github/workflows/")][:40],
        changes=[s[3:].decode(errors="replace") for s in dirty.split(b"\0") if s][:100],
    )


def safe(name):
    require(
        isinstance(name, str)
        and name
        and not name.startswith("/")
        and all(x not in ("", ".", "..", ".git") for x in name.split("/"))
        and not re.search(r"[\x00-\x1f\\]", name),
        "Invalid snapshot path",
    )
    require(
        not re.search(
            r"(^|/)(\.env($|\.)|id_rsa|id_ed25519|credentials|.*\.(pem|p12|key)$)", name, re.I
        ),
        "Sensitive filename excluded. Narrow the grant to project files.",
    )


def collect(root, rev, grant, include):
    files = {}
    total = 0
    names = grant.get("inputs")
    require(isinstance(names, list) and names, "Select project inputs")
    for name in names:
        safe(name.rstrip("/"))

    def allowed(name):
        return any(
            not prefix or name == prefix or name.startswith(prefix.rstrip("/") + "/") for prefix in names
        )

    rows = []
    for entry in git(root, "ls-tree", "-rlz", rev).split(b"\0"):
        if not entry:
            continue
        meta, name = entry.split(b"\t", 1)
        name = name.decode()
        if not allowed(name):
            continue
        safe(name)
        mode, kind, oid, size = meta.split()
        require(
            mode in (b"100644", b"100755") and kind == b"blob", "Symlink or submodule excluded: " + name
        )
        total += int(size)
        require(
            total <= 96 << 20 and int(size) <= 8 << 20 and len(rows) < 20000, "Narrow project inputs."
        )
        rows.append((name, mode == b"100755", oid))
    require(rows, "Empty project snapshot.")
    stream = git(root, "cat-file", "--batch", data=b"".join(oid + b"\n" for _, _, oid in rows))
    pos = 0
    for name, exe, oid in rows:
        end = stream.index(b"\n", pos)
        actual, kind, length = stream[pos:end].split()
        require(actual == oid and kind == b"blob", "Snapshot object mismatch")
        pos = end + 1
        files[name] = (exe, stream[pos : pos + int(length)])
        pos += int(length) + 1
    for name in include:
        safe(name)
        path = root / name
        require(
            allowed(name)
            and path.resolve() == path
            and path.is_file()
            and path.stat().st_size <= 8 << 20,
            "Choose a regular file inside the grant.",
        )
        files[name] = (bool(path.stat().st_mode & 0o111), path.read_bytes())
    require(sum(len(data) for _, data in files.values()) <= 96 << 20, "Snapshot too large")
    return files


def signature(files):
    return digest({k: [exe, digest(data)] for k, (exe, data) in files.items()})


def materialize(files, target):
    for name, (exe, data) in files.items():
        path = target / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        path.chmod(0o755 if exe else 0o644)
