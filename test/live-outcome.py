"""Opt-in ECVM retry proof with an offline Python acquisition check and stub model."""

import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os
from pathlib import Path
import subprocess as sp
import sys
import tempfile
import threading
import time

binary = Path(sys.argv[1]).resolve()
requests = []


class Gateway(BaseHTTPRequestHandler):
    def do_POST(self):
        text = json.loads(self.rfile.read(int(self.headers["Content-Length"])))["messages"][-1][
            "content"
        ]
        assert "DO_NOT_DISCLOSE" not in text
        requests.append(text)
        reply = {
            "edits": [
                dict(
                    path="retry.py",
                    before="return insert(key)",
                    after="return lookup(key) or insert(key)",
                )
            ]
        }
        if "Independently review" in text:
            reply = {"pass": True, "reason": "Serial retries reuse the existing result."}
        data = json.dumps({"choices": [{"message": {"content": json.dumps(reply)}}]}).encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


with tempfile.TemporaryDirectory() as tmp, ThreadingHTTPServer(("127.0.0.1", 0), Gateway) as server:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    repo = Path(tmp) / "checkout"
    repo.mkdir()

    def git(*args):
        sp.run(
            [
                "git",
                "-c",
                "user.email=test@example.com",
                "-c",
                "user.name=Test",
                "-c",
                "core.hooksPath=/dev/null",
                *args,
            ],
            cwd=repo,
            check=True,
        )

    git("init", "-q")
    (repo / "retry.py").write_text("""orders = []
def lookup(key):
    return next((n for k,n in orders if k==key), None)
def insert(key):
    orders.append((key,len(orders)+1))
    return len(orders)
def retry(key):
    return insert(key)
""")
    (repo / "checks.py").write_text("""from retry import retry
import sys
if sys.argv[1]=='control':
    assert retry("abc")!=retry("xyz")
else:
    assert retry("abc")==retry("abc"),"duplicate after retry"
""")
    (repo / "PROJECT.org").write_text("DO_NOT_DISCLOSE\n")
    git("add", ".")
    git("commit", "-qm", "serial retry regression")
    init = Path(tmp) / "init.ec"
    init.write_text(
        """(ns trial.init (:require [stellar.project :as project]))
(project/register! :checkout {:root "%s" :mobile true :mobile-decisions true
 :workflows {:retry {:check "python3 checks.py regression" :control "python3 checks.py control"
                     :failure "duplicate after retry" :packages ["python3"]
                     :inputs ["retry.py" "checks.py"] :edit ["retry.py"]
                     :model true :question "How should a repeat be handled?"
                     :choices {"Return original" [] "Reject" []}}}})
"""
        % repo
    )
    env = dict(
        os.environ,
        STELLAR_INIT=str(init),
        STELLAR_SOCKET=tmp + "/trial.sock",
        STELLAR_SESSION="trial",
        LOOM_MUX_INBOX_MOCK="1",
        LOOM_MUX_WEB_PORT="0",
        XDG_RUNTIME_DIR=tmp,
        XDG_STATE_HOME=tmp + "/state",
        STELLAR_MODEL_URL="http://127.0.0.1:" + str(server.server_port),
    )
    for key in (
        "NOTIFY_SOCKET",
        "DEEPSEEK_BASE_URL",
        "STELLAR_MODEL_KEY",
        "DEEPSEEK_API_KEY",
        "STELLAR_CLEAN",
    ):
        env.pop(key, None)
    assert env.get("STELLAR_ECVM_HOST") and env.get("ECVM_BUILD_RELEASE")

    def call(*args):
        proc = sp.run([binary, *args], cwd=repo, env=env, capture_output=True, timeout=45)
        data = json.loads(proc.stdout)
        assert data["ok"], data.get("error")
        return data.get("result", data)

    def start():
        daemon = sp.Popen([binary, "daemon"], cwd=repo, env=dict(env, HOME=tmp))
        for _ in range(150):
            if Path(env["STELLAR_SOCKET"]).is_socket():
                return daemon
            time.sleep(0.1)
        daemon.terminate()
        raise TimeoutError("daemon failed to start")

    def wait(states):
        for _ in range(150):
            row = call("outcome", "show", uid)
            if row["state"] not in states:
                return row
            time.sleep(1)
        raise TimeoutError("no receipt")

    daemon = start()
    try:
        goal = "Check serial order retries"
        row = call("outcome", "plan", goal)
        uid = row["id"]
        call("outcome", "start", uid, "1")
        decision = wait(["running", "queued"])
        assert decision["state"] == "decision", decision["tasks"]
        call("shutdown")
        daemon.wait(timeout=20)
        daemon = start()
        assert "Return original" in call("eval", "(stellar.core/owner-outcomes)")["value"]

        # Exercise the actual decision handler via a private test daemon.
        def answer(caller, version):
            msg = '{"id" "%s" "choice" "Return original" "version" %d}' % (uid, version)
            header = json.dumps("POST /api/action HTTP/1.1\r\nX-Stellar-Decision: 1\r\n\r\n")
            expr = '(stellar.core/queue-phone-answer {:caller "%s"} %s %s)' % (caller, header, msg)
            return call("eval", expr)["value"]

        assert ":ok false" in answer("guest", decision["version"])
        assert ":ok false" in answer("owner", decision["version"] - 1)
        assert ":queued true" in answer("owner", decision["version"])
        result = wait(["decision", "running", "queued"])
        assert result["state"] == "review", result["tasks"]
        assert len(requests) == 2
        assert not sp.check_output(["git", "diff"], cwd=repo)
        patch = sp.check_output([binary, "outcome", "patch", uid], env=env, cwd=repo)
        sp.run(["git", "apply", "--check"], input=patch, cwd=repo, check=True)
        git("commit", "--allow-empty", "-qm", "advance HEAD")
        assert not call("outcome", "show", uid)["current"]
        assert (
            sp.run([binary, "outcome", "patch", uid], env=env, cwd=repo, stdout=sp.DEVNULL).returncode
            != 0
        )
        print(
            "PASS isolated baseline, control, restart at decision, model draft and review, fresh VM, stale export denied"
        )
    finally:
        if daemon.poll() is None:
            call("shutdown")
            daemon.wait(timeout=20)
        server.shutdown()
