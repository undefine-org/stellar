"""Private loopback workspace. Interactive shells require explicit opt-in."""

import argparse
import fcntl
import hashlib
import json
import os
import secrets
import socket
import subprocess
import sys
import tempfile
import webbrowser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


def prism(*args, cwd=None):
    proc = subprocess.run(
        [options.binary, "prism", "--", *args],
        capture_output=True,
        check=False,
        text=True,
        timeout=90,
        cwd=cwd,
    )
    if not proc.stdout:
        raise ValueError(
            "Stellar could not start. Check the terminal and run stellar doctor."
        )
    return json.loads(proc.stdout)


def rpc(op, **fields):
    with socket.socket(socket.AF_UNIX) as client:
        client.settimeout(15)
        client.connect(endpoint)
        client.sendall(json.dumps(dict(op=op, **fields)).encode() + b"\n")
        with client.makefile("rb") as stream:
            return json.loads(stream.readline(8 << 20))


def layout(value=None, expected=None, workspace=""):
    if not layout_path:
        if value is not None:
            raise ValueError("Layout saving is disabled in clean mode.")
        return {}
    path = layout_path
    if workspace:
        if not isinstance(workspace, str) or len(workspace) > 1024:
            raise ValueError("Invalid workspace.")
        path = path.with_name(
            "canvas-" + hashlib.sha256(workspace.encode()).hexdigest() + ".json"
        )
    if value is None:
        data = path.read_bytes() if path.is_file() else b""
        return {
            "value": json.loads(data) if data else None,
            "revision": hashlib.sha256(data).hexdigest(),
        }
    if (
        not isinstance(value, dict)
        or set(value) != {"sessions", "jobs", "runs", "timeline"}
        or not all(
            isinstance(box, list)
            and len(box) == 4
            and all(isinstance(n, int) and 0 <= n <= 5000 for n in box)
            and 280 <= box[2] <= 1200
            and 180 <= box[3] <= 1200
            for box in value.values()
        )
    ):
        raise ValueError("Invalid panel positions.")
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with path.with_suffix(".lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if path.is_symlink() or layout(workspace=workspace)["revision"] != expected:
            raise ValueError("Another window saved a layout. Reload before saving.")
        with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
            f.write(json.dumps(value).encode())
        os.replace(f.name, path)
        return layout(workspace=workspace)


def registered():
    grants = rpc("prism", args=["projects"])["projects"]
    return {key: str(Path(spec["root"]).resolve()) for key, spec in grants.items()}


def dispatch(req):
    op = req.get("op")
    args = req.get("args", [])
    cwd = Path.cwd()
    if req.get("project"):
        key = req["project"]
        roots = registered()
        if (
            not isinstance(key, str)
            or key not in roots
            or roots[key] != req.get("root")
        ):
            raise ValueError("Project changed. Refresh and open the project again.")
        cwd = Path(roots[key])
    if not isinstance(args, list) or not all(
        isinstance(v, str) and 0 < len(v) <= 8192 and "\x00" not in v for v in args
    ):
        raise ValueError("Invalid arguments.")
    if (
        op == "outcome"
        and args
        and args[0]
        in {
            "today",
            "project",
            "plan",
            "show",
            "history",
            "start",
            "stop",
            "pause",
            "resume",
            "answer",
            "branch",
            "promote",
            "toggle",
        }
    ):
        cmd = [options.binary, "outcome", *args]
        result = subprocess.run(
            cmd, capture_output=True, check=False, text=True, timeout=45, cwd=cwd
        )
        if not result.stdout:
            raise ValueError(
                "Unable to use this outcome. Check your project and refresh."
            )
        return json.loads(result.stdout)
    if op == "layout":
        return {
            "ok": True,
            "layout": layout(
                req.get("value"), req.get("revision"), req.get("workspace")
            ),
        }
    if op == "board":
        board = rpc("canvas-board")
        if not board.get("ok"):
            raise ValueError(
                "Canvas needs the current Stellar daemon. Reopen it after upgrading."
            )
        roots = registered()
        board.update(
            roots=roots,
            cwd=str(cwd),
            folder=cwd.name,
            local=next((k for k, root in roots.items() if root == str(cwd)), cwd.name),
        )
        for tab in board["tabs"]:
            tab["interactive"] = (board["instance"], tab["id"]) in writable
        board["model"] = bool(
            os.getenv("STELLAR_MODEL_URL") or os.getenv("DEEPSEEK_BASE_URL")
        )
        return board
    if op == "diff" and not args:
        result = subprocess.run(
            [
                "git",
                "--no-pager",
                "--no-optional-locks",
                "-c",
                "core.fsmonitor=false",
                "diff",
                "--no-ext-diff",
                "--no-textconv",
                "--ignore-submodules=all",
                "HEAD",
                "--",
            ],
            cwd=cwd,
            capture_output=True,
            check=False,
            text=True,
            errors="replace",
            timeout=10,
        )
        if result.returncode:
            raise ValueError("A first commit is needed to compare changes.")
        return {
            "ok": True,
            "diff": result.stdout[:64000],
            "truncated": len(result.stdout) > 64000,
        }
    if op == "project":
        status = subprocess.run(
            [
                "git",
                "--no-pager",
                "--no-optional-locks",
                "-c",
                "core.fsmonitor=false",
                "status",
                "--short",
                "--branch",
                "--ignore-submodules=all",
            ],
            capture_output=True,
            check=False,
            text=True,
            errors="replace",
            timeout=10,
            cwd=cwd,
        )
        if status.returncode:
            raise ValueError(
                "Start stellar canvas in the Git checkout you want to inspect."
            )
        return {"ok": True, "summary": status.stdout[:16000]}
    if op == "plan":
        return prism("review", cwd=cwd)
    if op == "review" and args == ["run"]:
        return prism("review", "run", cwd=cwd)
    if op in ("model", "advise") and len(args) == 1:
        return prism(op, args[0])
    if op == "schedule" and len(args) == 3 and args[0] in ("pause", "enable"):
        action, job_id, revision = args
        agenda = rpc("jobs", args=["settings"])
        row = next((j for j in agenda.get("jobs", []) if j["id"] == job_id), None)
        if not row or agenda.get("revision") != revision:
            raise ValueError("Schedule changed. Open the job again.")
        if action == "enable" and (
            row.get("allowed") or row.get("blocked") or row.get("runtime") != "ecvm"
        ):
            raise ValueError(
                "Only authorized draft-only VM jobs can resume here. Use stellar settings."
            )
        return rpc("jobs", args=[action, job_id, revision])
    if op == "inspect" and len(args) == 1:
        return rpc("jobs", args=["inspect", args[0]])
    if op in ("read", "snooze", "wake") and len(args) == 3:
        return rpc(
            "canvas-thread", action=op, id=args[0], updated=args[1], instance=args[2]
        )
    if op in ("pane", "focus", "rename", "close-session", "parked", "active") and len(
        args
    ) == (4 if op == "rename" else 3):
        fields = {"tab": args[0], "expected": args[1], "instance": args[2]}
        if op == "rename":
            name = args[3].strip()
            if not name.isprintable() or not 1 <= len(name) <= 80:
                raise ValueError("Use a session name of 1 to 80 printable characters.")
            fields["name"] = name
        return rpc(
            "manage-session", action="close" if op == "close-session" else op, **fields
        )
    if op == "line" and len(args) == 4:
        tab, expected, instance, line = args
        pane = writable.get((instance, tab))
        if not pane or not line.isprintable() or len(line.encode()) > 2048:
            raise ValueError(
                "Use one short line in a shell opened by this interactive launcher."
            )
        return rpc(
            "manage-session",
            action="line",
            tab=tab,
            expected=expected,
            instance=instance,
            pane=pane,
            line=line,
        )
    if op == "shell" and not args:
        reply = rpc(
            "new-tab",
            cwd=str(cwd),
            project=req.get("project") or cwd.name,
            name=cwd.name or "Shell",
            focus=False,
        )
        if options.interactive and reply.get("ok"):
            tab = reply["tab"]
            writable[reply["instance"], tab["id"]] = tab["pane_id"]
        return reply
    if (
        op in ("ask", "set", "apply", "discard", "save", "undo", "restore", "at", "doc")
        and 1 <= len(args) <= 2
    ):
        return rpc("prism", args=[op, *args])
    raise ValueError("Unsupported canvas action.")


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, status, data):
        self.send_response(status)
        self.send_header(
            "Content-Type",
            "text/html; charset=utf-8" if data is html else "application/json",
        )
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header(
            "Content-Security-Policy",
            "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; "
            "connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'",
        )
        self.end_headers()
        try:
            self.wfile.write(data)
        except (BrokenPipeError, ConnectionResetError):
            # A tab can close or reload during a background refresh.
            return

    def do_GET(self):
        if self.path == "/" and self.headers.get("Host") == authority:
            self.reply(200, html)
        else:
            self.reply(404, b"{}")

    def do_POST(self):
        if (
            self.path != "/api"
            or self.headers.get("Host") != authority
            or self.headers.get("Origin") != "http://" + authority
            or not secrets.compare_digest(
                self.headers.get("X-Stellar", "").encode(), token.encode()
            )
        ):
            return self.reply(403, b"{}")
        try:
            self.connection.settimeout(10)
            length = int(self.headers.get("Content-Length", "0"))
            if not 0 < length <= 65536:
                raise ValueError("Invalid request size.")
            body = json.loads(self.rfile.read(length))
            if not isinstance(body, dict):
                raise TypeError("Expected an object.")
            reply = dispatch(body)
        except (OSError, TypeError, ValueError, subprocess.SubprocessError) as e:
            reply = {"ok": False, "error": str(e)}
        self.reply(200, json.dumps(reply).encode())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(prog="stellar canvas")
    parser.add_argument("binary", help=argparse.SUPPRESS)
    parser.add_argument("page", help=argparse.SUPPRESS)
    parser.add_argument(
        "--no-open",
        action="store_true",
        help="print the private URL without launching a browser",
    )
    parser.add_argument(
        "--interactive",
        action="store_true",
        help="allow the private URL to run commands in new Canvas shells as you",
    )
    options = parser.parse_args()
    writable = {}
    if options.interactive:
        print(
            "Interactive mode. Anyone with this private URL can run commands as you.",
            file=sys.stderr,
        )
    initial = prism("connect")
    if not initial.get("ok") or not initial.get("ticket"):
        raise SystemExit(
            "Canvas needs a Prism-capable daemon. Use stellar --clean canvas to try a separate workspace."
        )
    endpoint = initial["socket"]
    layout_path = (
        Path(initial["path"]).with_name("canvas.json") if initial.get("path") else None
    )
    token = secrets.token_urlsafe(32)
    html = Path(options.page).read_bytes()
    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        authority = "127.0.0.1:" + str(server.server_port)
        url = "http://" + authority + "/#" + token
        print(url, flush=True)
        print(
            "Private workspace URL. Keep it secret. Ctrl+C closes Canvas and leaves your sessions running.",
            flush=True,
        )
        if not options.no_open:
            webbrowser.open(url)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass
