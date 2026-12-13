"""Exercise the packaged Stellar daemon against disposable state only."""
import hashlib
import json
import re
import os
from pathlib import Path
import shutil
import subprocess as sp
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]


def wait_until(probe, timeout=35):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        if probe():
            return
        time.sleep(.15)
    raise AssertionError(f"Timed out waiting for {probe}")


def exercise(binary, home):
    env = dict(PATH=os.environ["PATH"], HOME=str(home), XDG_RUNTIME_DIR=str(home),
               XDG_STATE_HOME=str(home / "state"), STELLAR_SOCKET=str(home / "mux.sock"), LOOM_MUX_SOCKET=str(home / "legacy.sock"),
               SHELL="/bin/sh", USER="fixture", LOOM_MUX_WEB_PORT="0",
               LOOM_MUX_INBOX_MOCK="1")
    config = home / ".config/stellar"
    shutil.copytree(ROOT / "examples/offline", config)
    children = []

    def start(*args):
        p = sp.Popen([binary, "daemon", *args], env=env, cwd=home)
        children.append(p)
        return p

    def call(*args):
        raw = sp.check_output([binary, *args], env=env, cwd=home, timeout=30)
        reply = json.loads(raw)
        assert reply.get("ok", True), (args, reply)
        return reply

    try:
        first = start()
        wait_until(lambda: (home / "mux.sock").is_socket())
        assert call("doctor")["init"]["loaded?"]
        other = dict(env, STELLAR_SOCKET=str(home / "other.sock"), STELLAR_SESSION="other")
        competitor = sp.Popen([binary, "daemon"], env=other, cwd=home)
        children.append(competitor)
        wait_until((home / "other.sock").is_socket)
        def other_call(op):
            return json.loads(sp.check_output([binary, op], env=other, cwd=home, timeout=15))
        assert "scheduler.owner" in other_call("doctor")["init"]["error"]
        other_call("shutdown")
        competitor.wait(timeout=15)
        print("PASS competing scheduler refused", flush=True)
        assert call("jobs", "preview", "sample")["limit"] == 1
        ui = sp.check_output([binary, "settings"], env=env, cwd=home, timeout=20,
                             input="l\n3\nu\nU\nu\nn\nfirst-task\nu\nq\n", text=True)
        assert ui.count("Saved.") == 6, ui
        assert len(call("jobs", "list")["jobs"]) == 1
        assert call("jobs", "preview", "sample")["limit"] == 1
        def evaluate(expr):
            return call("eval", expr)["value"]
        assert evaluate('(do (show-job-card! 0 nil) (:id (:overlay @*state*)))') == "sample"
        evaluate('(job-card-key! (:overlay @*state*) "+")')
        assert call("jobs", "preview", "sample")["limit"] == 2
        evaluate('(job-card-key! (:overlay @*state*) "u")')
        assert call("jobs", "preview", "sample")["limit"] == 1
        evaluate('(job-card-key! (:overlay @*state*) "n")')
        new = call("jobs", "list")["jobs"][-1]
        assert new["state"] == "PAUSED" and new["id"].startswith("example-")
        assert call("jobs", "preview", new["id"])["execution"]["agent"] == "example"
        evaluate('(job-card-key! (:overlay @*state*) "u")')
        assert len(call("jobs", "list")["jobs"]) == 1
        evaluate('(job-card-key! (:overlay @*state*) "q")')
        run = call("jobs", "run", "sample")["run"]
        wait_until(lambda: call("jobs", "runs")["runs"][0]["state"] == "REVIEW")
        detail = call("jobs", "inspect", run)
        assert detail["state"] == "REVIEW" and detail["events"] and "Completed" in detail["report"]
        card = call("jobs", "runs")["runs"][0]
        assert card["artifact"] and not card["session"] and card["id"] == run, card
        assert len(call("ls")["tabs"]) == 1
        print("PASS detached worker with no PTY or client", flush=True)
        tab = call("new-tab", "--name", "handoff", "--", "/bin/sh")["tab"]
        time.sleep(.25)
        call("send-keys", tab["id"], "export STELLAR_FIXTURE=alive")
        def snapshot(label):
            # Keep only the shell identity and a digest, never terminal contents.
            call("send-keys", tab["id"], 'echo ' + label + '-$$-$STELLAR_FIXTURE')
            marker = re.compile(label + r"-(\d+)-alive")
            def shell_id():
                return marker.search(call("read-pane", tab["id"])["content"])
            wait_until(shell_id)
            report = call("jobs", "inspect", run)["report"]
            assert report == detail["report"]
            return {"shell": int(shell_id()[1]), "report": hashlib.sha256(report.encode()).hexdigest()}

        before = snapshot("BEFORE")
        handoff = home / "transfer.sock"
        second = start("--handoff-recv", str(handoff))
        wait_until(handoff.is_socket)
        assert call("handoff-send", str(handoff))["handed_off"] == 1
        first.wait(timeout=30)
        wait_until(lambda: (home / "mux.sock").is_socket(), timeout=30)
        after = snapshot("AFTER")
        assert before == after
        assert call("jobs", "runs")["runs"][0]["artifact"] == card["artifact"]
        call("shutdown")
        second.wait(timeout=30)
        print("PASS live shell handoff and run history recovery")
        return [dict(before, service=first.pid), dict(after, service=second.pid)]
    finally:
        for child in children:
            if child.poll() is None:
                child.terminate()
                child.wait(timeout=5)


def review_permissions(binary, home):
    import socket
    (home / "scripts").mkdir()
    (home / "scripts/with-workspace").touch()

    config = home / ".config/stellar"
    config.mkdir(parents=True)
    (config / "init.ec").write_text("""(ns fixture.init (:require [stellar.jobs :as jobs]))
(jobs/install! "reviews.ec.org"
 {:grants {"check" {:repo "o/r" :commands 1 :allow ["pr.comment" "pr.push"]}}})
""")
    agenda = config / "reviews.ec.org"
    document = """* ACTIVE Check
:PROPERTIES:
:SOURCE: github-prs
:REPO: o/r
:RUNTIME: ecvm
:ALLOW: pr.comment pr.suggest pr.push
:END:
Check the patch.
"""
    agenda.write_text(document)
    target = dict(repo="o/r", number="7", head_sha="a"*40, base_sha="b"*40, head_repo="o/r", head_ref="topic", base="main")
    poll = json.dumps([dict(number=7, title="Fixture", head=dict(sha="a"*40, repo=dict(full_name="o/r"), ref="topic"), base=dict(sha="b"*40, ref="main"))])
    for name, body in {
        "gh": f"""if [ "$1" = api ]; then echo '{poll}'; fi""",
        "git": "exit 0",
        "claude": """while [ "$1" != --mcp-config ]; do shift; done
echo "$2" > "$HOME/config.tmp"
mv "$HOME/config.tmp" "$HOME/server.json"
for i in $(seq 1 90); do [ -d "$HOME" ] && [ ! -e "$HOME/finished" ] || exit 0; sleep .5; done""",
    }.items():
        executable = home / name
        executable.write_text("#!/bin/sh\nset -eu\n" + body + "\n")
        executable.chmod(0o700)
    sock = str(home / "review.sock")
    env = dict(PATH=str(home) + ":" + os.environ["PATH"], HOME=str(home), XDG_RUNTIME_DIR=str(home),
               STELLAR_SOCKET=sock, STELLAR_ECVM_HOST="fixture.invalid", STELLAR_ECVM_SDK=str(home),
               LOOMUX_ECVM=str(ROOT / "src/ecvm_workspace"), SHELL="/bin/sh", USER="fixture",
               LOOM_MUX_WEB_PORT="0", LOOM_MUX_INBOX_MOCK="1")
    daemon = sp.Popen([binary, "daemon"], env=env, cwd=home)
    try:
        wait_until((home / "server.json").exists)
        args = json.loads((home / "server.json").read_text())["mcpServers"]["review"]["args"]
        assert args[-4] == "pr.comment pr.push" and args[-3] == sock, args
        run, attempt = args[-2:]
        def ask(action, expected=True, token=attempt, **changes):
            request = dict(target, **changes, op="authorize-review", action=action, run=run, attempt=token)
            with socket.socket(socket.AF_UNIX) as conn:
                conn.settimeout(5)
                conn.connect(sock)
                conn.sendall(json.dumps(request).encode() + b"\n")
                assert json.loads(conn.makefile("rb").readline())["ok"] == expected, action
        ask("guest.shell")
        ask("guest.shell", False)
        ask("draft", False, token="old")
        ask("pr.comment", False, number="8")
        ask("pr.suggest", False)
        ask("pr.comment")
        ask("pr.push", False, head_ref="other")
        ask("pr.push", False, head_repo="fork/r")
        ask("pr.push", False, base="release")
        ask("pr.push")
        def jobs(*args):
            return json.loads(sp.check_output([binary, "jobs", *args], env=env, cwd=home, timeout=15))
        revision = jobs("list")["revision"]
        assert not jobs("permissions", "check", "suggestions", revision)["ok"]
        assert not jobs("permissions", "check", "arbitrary", revision)["ok"]
        assert jobs("draft", "check", revision)["ok"]
        assert agenda.read_text() == document.replace(":ALLOW: pr.comment pr.suggest pr.push", ":ALLOW:")
        ask("pr.comment", False)
        ask("pr.push", False)
        ask("draft")
        changed = jobs("permissions", "check", "comments", jobs("list")["revision"])
        assert changed["ok"], changed
        ask("pr.comment")
        ask("pr.push", False)
        agenda.unlink()
        ask("draft", False)
        agenda.write_text(document)
        ask("draft")
        assert not jobs("revoke", run, "old")["ok"]
        assert jobs("revoke", run, attempt)["ok"]
        assert jobs("revoke", run, attempt)["ok"]
        ask("draft", False)
        assert jobs("runs")["runs"][0]["revoked"]
        print("PASS automatic review admission, scoped socket authorization and live revocation")
    finally:
        (home / "finished").touch()
        daemon.terminate()
        daemon.wait(timeout=5)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="stellar-test-") as tmp:
        exercise(Path(sys.argv[1]).resolve(), Path(tmp))
    with tempfile.TemporaryDirectory(prefix="stellar-review-") as tmp:
        review_permissions(Path(sys.argv[1]).resolve(), Path(tmp))
