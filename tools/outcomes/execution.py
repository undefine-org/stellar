"""One isolated ECVM workspace per receipt. No fallback to the host."""

import difflib
import json
import os
from pathlib import Path
import subprocess as sp
import tempfile

from project import materialize, require, signature

HERE = Path(__file__).resolve().parent


def guest(files, command, packages, attempt, timeout):
    sdk = Path(os.environ["STELLAR_ECVM_SDK"])
    with tempfile.TemporaryDirectory(prefix="stellar-check-") as tmp:
        stage = Path(tmp)
        materialize(files, stage / "project")
        (stage / "config.json").write_text("{}")
        request = dict(op="launch", count=1, request=attempt, task=command, packages=packages)
        (stage / "request").write_text(json.dumps(request))
        env = dict(os.environ, ECVM_BUILD_HOST=os.environ["STELLAR_ECVM_HOST"])
        argv = [
            sdk / "scripts/with-workspace",
            stage,
            env["LOOM_TUI_EC"],
            "--cold",
            "-p",
            sdk / "src",
            "run",
            HERE / "guest.ec",
            "--",
            stage / "request",
            stage / "receipt",
        ]
        # Let the workspace wrapper clean up leases even if the admission expires.
        result = sp.run(
            argv, env=env, stdout=sp.DEVNULL, stderr=sp.DEVNULL, stdin=sp.DEVNULL, timeout=timeout + 620
        )
        if result.returncode or not (stage / "receipt").exists():
            raise ConnectionError(
                "No ECVM receipt. Check builder and workspace cleanup before retrying."
            )
        row = json.loads((stage / "receipt").read_bytes())
        require(type(row.get("exit")) is int, "Missing command exit status")
        return dict(
            guest=row["id"],
            exit=row["exit"],
            ms=row.get("ms"),
            command=command,
            output=row.get("output", "")[-12000:],
            tree=signature(files),
            packages=packages,
        )


def completion(prompt):
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "prompt"
        path.write_text(prompt)
        proc = sp.run(
            [
                os.environ["LOOM_TUI_EC"],
                "--cold",
                "-p",
                os.environ["STELLAR_MODULES"],
                "run",
                HERE / "model.ec",
                "--",
                path,
            ],
            capture_output=True,
            timeout=90,
        )
        require(not proc.returncode, "The configured model could not produce a structured draft.")
        return json.loads(proc.stdout)


def draft(files, edits, allowed):
    require(isinstance(edits, list) and 1 <= len(edits) <= 20, "Expected 1–20 bounded edits")
    candidate = files.copy()
    for edit in edits:
        path, old, new = (edit[k] for k in ("path", "before", "after"))
        require(path in allowed and path in files, "Edit outside the project grant")
        exe, data = candidate[path]
        text = data.decode()
        require(old and text.count(old) == 1 and old != new, "Edit must match exactly once in " + path)
        text = text.replace(old, new, 1)
        require(len(text.encode()) <= 2 << 20 and "\x00" not in text, "Invalid text edit")
        candidate[path] = exe, text.encode()
    patch = ""
    for name in sorted(allowed):
        if files[name] != candidate[name]:
            before, after = [tree[name][1].decode() for tree in (files, candidate)]
            require(before.endswith("\n") and after.endswith("\n"), "Preserve final newlines")
            patch += "".join(
                difflib.unified_diff(
                    before.splitlines(True), after.splitlines(True), "a/" + name, "b/" + name
                )
            )
    require(patch and len(patch.encode()) <= 65536, "Expected a small nonempty draft")
    return candidate, patch
