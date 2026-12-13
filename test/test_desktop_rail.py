#!/usr/bin/env python3
"""The desktop sidebar's RPC: desktop-view (the Work rail as data) and
desktop-act (what the user did there), against a real daemon.

  LOOM_TUI_EC=/path/to/enchant-native python3 test/test_desktop_rail.py
"""
import json
import os
import shlex
import shutil
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path

SRC = Path(__file__).resolve().parent.parent / "loom-mux"
EC = os.environ.get("LOOM_TUI_EC") or "ec"
LIBGHOSTTY = os.environ.get(
    "LOOMUX_LIBGHOSTTY_VT",
    "/nix/store/anybc8xz80p3pm28pjw0nkx6js3mdxz0-libghostty-vt-0.1.0-unstable-2026-08-06/lib/libghostty-vt.so",
)
fails = 0


def check(ok, what, detail=""):
    global fails
    print(("[PASS] " if ok else "[FAIL] ") + what + ("" if ok else f"  {detail}"))
    if not ok:
        fails += 1


def rpc(sock, msg, timeout=10):
    s = socket.socket(socket.AF_UNIX)
    s.settimeout(timeout)
    s.connect(sock)
    s.sendall((json.dumps(msg) + "\n").encode())
    buf = b""
    while b"\n" not in buf:
        chunk = s.recv(65536)
        if not chunk:
            break
        buf += chunk
    s.close()
    return json.loads(buf.split(b"\n")[0])


def main():
    with tempfile.TemporaryDirectory() as tmp:
        lp = Path(tmp) / "lp" / "stellar" / "core"
        lp.mkdir(parents=True)
        for f in SRC.glob("*.ec"):
            if f.name != "loom_mux.ec":
                shutil.copyfile(f, lp / f.name)
        (lp.parents[1] / "ec").mkdir()
        shutil.copyfile(SRC / "harness.ec", lp.parents[1] / "ec/harness.ec")
        home = Path(tmp) / "home"
        (home / ".config" / "loom-mux").mkdir(parents=True)
        sock = os.path.join(tmp, "t.sock")
        env = dict(os.environ, HOME=str(home), LOOMUX_LIBGHOSTTY_VT=LIBGHOSTTY,
                   LOOM_MUX_SOCKET=sock, LOOM_MUX_SESSION="desk", SHELL="/bin/sh")
        base = [EC, "--cold", "-p", str(Path(tmp) / "lp"), "run", str(SRC / "loom_mux.ec"), "--"]
        # Hold discovery until both picker entry points have been exercised.
        worker = Path(tmp) / "loom-mux"
        worker.write_text("#!/bin/sh\nwhile [ -d \"$HOME\" ] && [ ! -f \"$HOME/ready\" ]; do sleep .05; done\n"
                          + "exec " + shlex.join(base) + ' "$@"\n')
        worker.chmod(0o700)
        env.update(LOOM_MUX_BIN=str(worker), LOOM_MUX_WEB_PORT="0", LOOM_MUX_INBOX_MOCK="1")
        # Keep the daemon away from the workstation inbox.
        fake_work = Path(tmp) / "work"
        fake_work.write_text("#!/bin/sh\necho '{}'\n")
        fake_work.chmod(0o700)
        env["PATH"] = tmp + os.pathsep + env["PATH"]
        repo = home / "code" / "test-checkout" / ".git"
        repo.mkdir(parents=True)
        (repo / "index").touch()
        d = subprocess.Popen(base + ["daemon"], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
        client = None
        try:
            for _ in range(200):
                if os.path.exists(sock):
                    break
                time.sleep(0.05)

            def evaluate(code):
                return rpc(sock, {"op": "eval", "code": code}).get("value")

            for action in ("Alt+n", "sidebar +"):
                if action == "Alt+n":
                    evaluate(r'(handle-client-input! "\u001bn")')
                else:
                    rpc(sock, {"op": "desktop-act", "act": "new"})
                check(evaluate("(name (get-in @*state* [:overlay :kind]))") == "new-agent"
                      and evaluate("(get-in @*state* [:work :projects-loaded?])") == "false",
                      f"{action} opens before discovery completes")
                if action == "Alt+n":
                    evaluate(r'(handle-client-input! "\u001b")')
            evaluate('(handle-client-input! "t")')
            (home / "ready").touch()
            for _ in range(100):
                if evaluate("(get-in @*state* [:work :projects-loaded?])") == "true":
                    break
                time.sleep(.05)
            check(evaluate("(:name (first (get-in @*state* [:work :projects])))") == "test-checkout"
                  and evaluate("(get-in @*state* [:overlay :buf])") == "t",
                  "background results arrive without clearing the filter")
            evaluate(r'(handle-client-input! "\u001b")')

            for name, proj in [("alpha-task", "alpha"), ("beta-task", "beta")]:
                subprocess.run(base + ["new-tab", "--name", name, "--project", proj, "--", "/bin/sh"],
                               env=env, capture_output=True, timeout=20)
            time.sleep(0.5)

            m = rpc(sock, {"op": "desktop-view"})
            items = [r for r in m.get("rows", []) if r["k"] == "item"]
            hdrs = [r for r in m.get("rows", []) if r["k"] == "hdr"]
            check(m.get("ok") and m.get("view") == "triage", "desktop-view answers with the triage view", m)
            check({r["title"] for r in items} >= {"alpha-task", "beta-task"}, "every session is a row", items)
            check(len(hdrs) >= 2 and all(h["tone"] == "project" for h in hdrs), "rows are grouped by project", hdrs)
            check(all(r["glyph"] and r["state"] and "sub" in r for r in items), "rows carry glyph, state and subline", items[:1])
            check([n["id"] for n in m["nav"]] == ["triage", "inbox", "projects"], "nav lists the three views", m["nav"])

            same = rpc(sock, {"op": "desktop-view", "rev": m["rev"]})
            check(same.get("same") is True and "rows" not in same, "an unchanged rail costs one line", same)

            target = next(r for r in items if not r["sel"])
            r = rpc(sock, {"op": "desktop-act", "act": "select", "idx": target["idx"]})
            sel = [x for x in r["rows"] if x.get("sel")]
            check(len(sel) == 1 and sel[0]["title"] == target["title"], "select moves the cursor to the clicked row", sel)
            check(r["rev"] != m["rev"], "a changed rail has a new revision")

            r = rpc(sock, {"op": "desktop-act", "act": "open", "idx": target["idx"]})
            check(r.get("focus") == "stage", "open enters the session", r.get("focus"))
            r = rpc(sock, {"op": "desktop-act", "act": "select", "idx": target["idx"]})
            check(r.get("focus") == "rail", "selecting again leaves the session", r.get("focus"))

            r = rpc(sock, {"op": "desktop-act", "act": "key", "keys": "s"})
            check(r.get("mode") == "status", "keys reach the rail (s groups by status)", r.get("mode"))
            r = rpc(sock, {"op": "desktop-act", "act": "view", "view": "projects"})
            check(r.get("view") == "projects", "view switches the rail", r.get("view"))
            r = rpc(sock, {"op": "desktop-act", "act": "view", "view": "triage"})

            rpc(sock, {"op": "new-tab", "name": "third", "project": "gamma", "cmd": "/bin/sh"})
            m = rpc(sock, {"op": "desktop-view"})
            titles = [row["title"] for row in m["rows"] if row["k"] == "item"]
            # Redefining a var clears the native bytecode cache. Exercise
            # the same poll path before and after that transition.
            def retained_cells():
                return evaluate("(let [n (ec.atom/live-count)] "
                                "(dotimes [i 100] (drain-ready-ptys! [-1])) "
                                "(- (ec.atom/live-count) n))")

            evaluate("(def *rail-reload-test* 1)")
            retained_cells()
            evaluate("(def *rail-reload-test* 2)")
            retained_cells()
            retained = retained_cells()
            check(retained == "0", "PTY polling retains no atoms after hot reload", retained)

            rpc(sock, {"op": "desktop-act", "act": "open", "idx": 1})
            rpc(sock, {"op": "close-tab", "tab": titles[1]})
            m = rpc(sock, {"op": "desktop-view"})
            check(m["focus"] == "rail" and [r["title"] for r in m["rows"] if r.get("sel")] == [titles[2]],
                  "closing the middle session previews its next neighbour", m)
            rpc(sock, {"op": "desktop-act", "act": "open", "idx": 1})
            rpc(sock, {"op": "send-keys", "target": titles[2], "text": "exit", "enter": True})
            for _ in range(100):
                m = rpc(sock, {"op": "desktop-view"})
                if len([r for r in m["rows"] if r["k"] == "item"]) == 1:
                    break
                time.sleep(.05)
            check(m["focus"] == "rail" and [r["title"] for r in m["rows"] if r.get("sel")] == [titles[0]],
                  "exiting the last shell in the rail previews the previous session", m)

            rpc(sock, {"op": "desktop-act", "act": "open", "idx": 0})
            rpc(sock, {"op": "new-tab", "name": "background", "cmd": "/bin/sh", "focus": False})
            rpc(sock, {"op": "close-tab", "tab": "background"})
            m = rpc(sock, {"op": "desktop-view"})
            check(m["focus"] == "stage" and [r["title"] for r in m["rows"] if r.get("sel")] == [titles[0]],
                  "closing a background session leaves the active shell focused")
            rpc(sock, {"op": "close-tab", "tab": titles[0]})
            m = rpc(sock, {"op": "desktop-view"})
            check(m["focus"] == "rail" and not any(r["k"] == "item" for r in m["rows"]),
                  "closing the only session returns to an empty rail")

            # A stage client sees no rail: the session gets the whole terminal.
            client = subprocess.Popen(["script", "-qfc", " ".join(base + ["attach", "--stage"]) + "", "/dev/null"],
                                      env=dict(env, COLUMNS="120", LINES="30"), stdin=subprocess.PIPE,
                                      stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            ok = False
            for _ in range(100):
                time.sleep(0.1)
                v = rpc(sock, {"op": "desktop-view"})
                if v.get("stage-client"):
                    ok = True
                    break
            check(ok, "attach --stage registers a stage client")
            rows = rpc(sock, {"op": "eval", "code": "(:left-w (work-layout-metrics @*state*))"})
            check("0" == str(rows.get("result", rows.get("value", ""))).strip(), "a stage client's rail is collapsed", rows)
        finally:
            (home / "ready").touch()
            if client:
                client.kill()
            d.terminate()
            try:
                d.wait(5)
            except subprocess.TimeoutExpired:
                d.kill()
    print(f"{'OK' if fails == 0 else 'FAILED'}: desktop rail ({fails} failed)")
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
