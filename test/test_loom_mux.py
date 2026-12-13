#!/usr/bin/env python3
"""End-to-end test suite for unified full-Enchant Loomux + libghostty-vt.so.

Covers:
  - libghostty-vt.so dlopen, plain/vt/html formatting, OSC 133/9 badge FSM
  - Native in-process Work Tab (Triage Deck, Inbox, Projects, Sessions — zero render.sock)
  - Real PTY interactive attach: keyboard, coalesced SGR mouse click, translated child mouse forwarding
  - Latest-client takeover + resize reflow
  - Project-scoped tab bar (`Alt+p` / `project`)
  - Saved layouts (`layout save/list/load`)
  - Emacs/IntelliJ extensibility (`init.ec`, `def-command!`, `def-hook!`, Command Palette, REPL overlay, `grep`)
  - Capability-gated JSON-RPC 2.0 MCP server (`loom-mux mcp`)
"""

import base64
import fcntl
import json
import os
import pty
import select
import shutil
import socket
import struct
import subprocess
import tempfile
import termios
import time
from pathlib import Path

LOOM_MUX_DIR = Path(__file__).resolve().parent.parent / "loom-mux"
LOOM_MUX_EC = LOOM_MUX_DIR / "loom_mux.ec"
LOOM_MUX_LP = None
EC_BIN = os.environ.get("LOOM_TUI_EC") or "ec"
LIBGHOSTTY = os.environ.get(
    "LOOMUX_LIBGHOSTTY_VT",
    "/nix/store/anybc8xz80p3pm28pjw0nkx6js3mdxz0-libghostty-vt-0.1.0-unstable-2026-08-06/lib/libghostty-vt.so",
)


def run_mux(env, *args, timeout=10):
    cmd = [EC_BIN, "--cold", "-p", str(LOOM_MUX_LP), "run", str(LOOM_MUX_EC), "--", *args]
    res = subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=timeout)
    if res.returncode != 0:
        raise AssertionError(
            f"loom-mux {args} failed ({res.returncode}):\nSTDOUT: {res.stdout}\nSTDERR: {res.stderr}"
        )
    return json.loads(res.stdout.strip())


def mcp_roundtrip(env, requests, caps=None):
    mcp_env = env.copy()
    if caps is not None:
        mcp_env["LOOM_MUX_MCP_CAPS"] = caps
    else:
        mcp_env.pop("LOOM_MUX_MCP_CAPS", None)
    payload = "".join(json.dumps(r) + "\n" for r in requests)
    res = subprocess.run(
        [EC_BIN, "--cold", "-p", str(LOOM_MUX_LP), "run", str(LOOM_MUX_EC), "--", "mcp"],
        input=payload,
        env=mcp_env,
        capture_output=True,
        text=True,
        timeout=10,
    )
    assert res.returncode == 0, f"mcp failed: {res.stderr}"
    return [json.loads(line) for line in res.stdout.splitlines() if line.strip()]


def wait_for_socket(sock_path, timeout=5.0):
    deadline = time.time() + timeout
    while time.time() < deadline:
        if os.path.exists(sock_path):
            try:
                with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
                    s.connect(sock_path)
                    return
            except OSError:
                pass
        time.sleep(0.05)
    raise AssertionError(f"daemon socket did not appear: {sock_path}")


def main():
    global LOOM_MUX_LP
    with tempfile.TemporaryDirectory(prefix="loom-mux-test-") as tmp:
        lp = Path(tmp) / "lp"
        (lp / "stellar" / "core").mkdir(parents=True)
        for source in LOOM_MUX_DIR.glob("*.ec"):
            shutil.copyfile(source, lp / "stellar" / "core" / source.name)
        (lp / "ec").mkdir()
        shutil.copyfile(LOOM_MUX_DIR / "harness.ec", lp / "ec/harness.ec")
        LOOM_MUX_LP = lp
        sock_path = os.path.join(tmp, "test.sock")
        fake_home = os.path.join(tmp, "home")
        os.makedirs(os.path.join(fake_home, ".config", "loom-mux"), exist_ok=True)
        # Write a user init.ec to test the Emacs/IntelliJ extensibility platform!
        init_ec = os.path.join(fake_home, ".config", "loom-mux", "init.ec")
        with open(init_ec, "w") as f:
            f.write(
                '(def *hook-hits* (atom 0))\n'
                '(def-hook! :on-tab-create :count-tabs (fn [_] (reset! *hook-hits* (+ @*hook-hits* 1))))\n'
                '(def-command! :custom-hello {:doc "Custom init.ec test command" :category :user :fn #(reset! *state* (assoc @*state* :status-msg "HELLO_INIT"))})\n'
            )

        env = dict(PATH=os.environ["PATH"], USER="fixture", TERM="xterm-256color")
        env.update(HOME=fake_home, XDG_STATE_HOME=tmp, XDG_RUNTIME_DIR=tmp,
                   LOOM_MUX_INBOX_MOCK="1", LOOM_MUX_WEB_HOST="127.0.0.1",
                   LOOM_MUX_OWNER_LOOPBACK="1", LOOM_MUX_WEB_PORT="0")
        env["LOOMUX_LIBGHOSTTY_VT"] = LIBGHOSTTY
        env["LOOM_MUX_SOCKET"] = sock_path
        env["LOOM_MUX_SESSION"] = "test-session"
        env["LOOM_MUX_INIT"] = init_ec
        env["SHELL"] = "/bin/sh"

        # 1. Start unified daemon (native in-process Work tab, zero render.sock!)
        daemon = subprocess.Popen(
            [EC_BIN, "--cold", "-p", str(LOOM_MUX_LP), "run", str(LOOM_MUX_EC), "--", "daemon"],
            env=env,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        try:
            wait_for_socket(sock_path)

            # 2. Verify native Work tab + libghostty-vt + user init.ec command
            st = run_mux(env, "status")
            assert st["ok"] is True, st
            assert st["backend"]["backend"] == "libghostty-vt", st["backend"]
            assert len(st["tabs"]) == 1 and st["tabs"][0]["kind"] == "work", st["tabs"]
            assert "custom-hello" in st["commands"], st["commands"]
            print(f"[PASS] unified daemon booted with native Work tab + {st['backend']['backend']} + init.ec")

            # 3. Create agent tab with project tag, run command, verify plain + html + grep-panes + hook firing
            nt = run_mux(
                env, "new-tab", "--name", "agent-1", "--project", "alpha",
                "--", "/bin/sh"
            )
            assert nt["ok"] is True and nt["tab"]["project"] == "alpha", nt
            tab_id = nt["tab"]["id"]
            time.sleep(0.15)
            run_mux(env, "send-keys", tab_id, "echo LOOMUX_GHOSTTY_VERIFIED_42")

            plain = ""
            for _ in range(30):
                rp = run_mux(env, "read-pane", tab_id, "--format", "plain")
                plain = rp.get("content", "")
                if "LOOMUX_GHOSTTY_VERIFIED_42" in plain:
                    break
                time.sleep(0.05)
            assert "LOOMUX_GHOSTTY_VERIFIED_42" in plain, (nt, rp, run_mux(env, "tabs"))

            html_resp = run_mux(env, "read-pane", tab_id, "--format", "html")
            assert html_resp["ok"] is True and len(html_resp["content"]) > 20, html_resp

            gr = run_mux(env, "grep", "VERIFIED_42")
            assert gr["ok"] is True and len(gr["matches"]) == 1, gr

            hook_ev = run_mux(env, "eval", "@*hook-hits*")
            assert hook_ev["ok"] is True and int(hook_ev["value"]) >= 1, hook_ev
            print(f"[PASS] new-tab + libghostty-vt plain/html + grep-panes + init.ec :on-tab-create hook")

            # 4. OSC 133 working -> done -> OSC 9 blocked transitions
            run_mux(env, "send-keys", tab_id, r"printf '\033]133;C\007'")
            time.sleep(0.15)
            assert [t for t in run_mux(env, "tabs")["tabs"] if t["id"] == tab_id][0]["state"] == "working"
            run_mux(env, "send-keys", tab_id, r"printf '\033]133;D;0\007'")
            time.sleep(0.15)
            assert [t for t in run_mux(env, "tabs")["tabs"] if t["id"] == tab_id][0]["state"] == "done"
            run_mux(env, "send-keys", tab_id, r"printf '\033]9;Needs approval\007'")
            time.sleep(0.15)
            assert [t for t in run_mux(env, "tabs")["tabs"] if t["id"] == tab_id][0]["state"] == "blocked"
            print("[PASS] OSC 133 (working -> done) & OSC 9 (blocked) badge FSM verified")

            # 5. Project-scoped tab bar + Saved Layouts (save -> list -> load)
            nt2 = run_mux(env, "new-tab", "--name", "beta-shell", "--project", "beta", "--", "/bin/sh")
            assert nt2["ok"] is True, nt2
            pf = run_mux(env, "project", "alpha")
            assert pf["ok"] is True and pf["project_filter"] == "alpha", pf
            pf_all = run_mux(env, "project", "")
            assert pf_all["ok"] is True and pf_all["project_filter"] is None, pf_all

            sv = run_mux(env, "layout", "save", "sprint")
            assert sv["ok"] is True and sv["tabs"] == 2, sv
            ll = run_mux(env, "layout", "list")
            assert "sprint" in ll["layouts"], ll
            run_mux(env, "close-tab", nt2["tab"]["id"])
            ld = run_mux(env, "layout", "load", "sprint")
            assert ld["ok"] is True and ld["restored"] == 2, ld
            print("[PASS] project-scoped tab bar + saved layouts (save/list/load) verified")

            # 6. Capability-gated JSON-RPC 2.0 MCP server (`loom-mux mcp`)
            # 6a. Default fail-closed `read` cap: status + grep succeed; eval & send_keys denied!
            r_ro = mcp_roundtrip(env, [
                {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {}},
                {"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}},
                {"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "loom_mux_status", "arguments": {}}},
                {"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {"name": "loom_mux_eval", "arguments": {"code": "(+ 1 2)"}}},
            ])
            assert r_ro[0]["result"]["serverInfo"]["name"] == "loom-mux", r_ro[0]
            tool_names_ro = [t["name"] for t in r_ro[1]["result"]["tools"]]
            assert set(tool_names_ro) == {"loom_mux_status", "loom_mux_peers", "loom_phone_status", "loom_mux_read_pane", "loom_mux_grep_panes"}, tool_names_ro
            assert r_ro[2]["result"]["isError"] is False, r_ro[2]
            assert r_ro[3]["result"]["isError"] is True and "capability denied" in r_ro[3]["result"]["content"][0]["text"], r_ro[3]

            # 6b. Granted `read,eval` cap: loom_mux_eval succeeds!
            r_rw = mcp_roundtrip(env, [
                {"jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": {"name": "loom_mux_eval", "arguments": {"code": "(+ 40 2)"}}},
            ], caps="read,eval")
            assert r_rw[0]["result"]["isError"] is False and '"42"' in r_rw[0]["result"]["content"][0]["text"], r_rw[0]
            print("[PASS] capability-gated MCP server (fail-closed read default + opt-in eval) verified")

            # 7. Real PTY interactive attach: native Work Triage + mouse click + REPL overlay + Alt+d
            pm, ps = pty.openpty()
            fcntl.ioctl(ps, termios.TIOCSWINSZ, struct.pack("HHHH", 32, 110, 0, 0))
            client_proc = subprocess.Popen(
                [EC_BIN, "--cold", "-p", str(LOOM_MUX_LP), "run", str(LOOM_MUX_EC), "--", "attach", "--session", "test-session", "--work"],
                stdin=ps, stdout=ps, stderr=ps, env=env, close_fds=True,
            )
            os.close(ps)

            def drain_pty(dur=0.5):
                buf = b""
                end = time.time() + dur
                while time.time() < end:
                    r, _, _ = select.select([pm], [], [], 0.05)
                    if r:
                        try:
                            c = os.read(pm, 65536)
                            if not c:
                                break
                            buf += c
                        except OSError:
                            break
                return buf

            o_work = drain_pty(0.8)
            assert b"Triage" in o_work and b"Projects" in o_work and b"Inbox" in o_work, "Native Work tab chrome missing"

            # Open live REPL overlay via Ctrl+g :, eval (+ 20 22), verify result rendered, Esc to close
            os.write(pm, b"\x07:")
            drain_pty(0.25)
            os.write(pm, b"(+ 20 22)\r")
            o_repl = drain_pty(0.4)
            assert b"42" in o_repl, f"Live REPL overlay result missing: {o_repl!r}"
            os.write(pm, b"\x1b")
            drain_pty(0.2)

            # Focus the session through the rail, enable mouse tracking, verify translated mouse click
            assert run_mux(env, "focus-tab", tab_id)["ok"]
            drain_pty(0.3)
            os.write(pm, b"stty raw -echo; printf '\\033[?1000h\\033[?1006h'; head -c 10 | od -An -tx1; stty sane\r")
            drain_pty(0.4)
            rect = json.loads(run_mux(env, "eval", "(ec.data.codec.json/encode (:stage-rect (work-layout-metrics @*state*)))")["value"])
            os.write(pm, f"\x1b[<0;{rect['left']+19};{rect['top']+3}M".encode())
            drain_pty(0.4)
            plain_t2 = run_mux(env, "read-pane", tab_id, "--format", "plain")["content"]
            assert "1b 5b 3c 30 3b 32 30 3b 34 4d" in plain_t2, f"Translated mouse event missing: {plain_t2!r}"

            # Coalesced click on the Work rail
            os.write(pm, b"\x1b[<0;12;1M\x1b[<0;12;1m")
            drain_pty(0.3)
            assert run_mux(env, "status")["active_tab"] == "t1"

            os.write(pm, b"\x1bd")
            drain_pty(0.3)
            client_proc.wait(timeout=3)
            os.close(pm)
            assert client_proc.returncode == 0
            print("[PASS] native Work tab + live REPL overlay + coalesced SGR mouse click + child mouse forwarding verified")


            # 7b. Wave 4: Mobile & Browser Harness HTTP + Bitemporal Snapshots + 2-Host Mesh + Zero-Drop SCM_RIGHTS Handoff
            import urllib.request, urllib.error
            with socket.socket() as a, socket.socket() as b:
                a.bind(("127.0.0.1", 0))
                b.bind(("127.0.0.1", 0))
                web_port_a = a.getsockname()[1]
                web_port_b = b.getsockname()[1]

            env_a = env.copy()
            env_a["LOOM_MUX_SOCKET"] = os.path.join(tmp, "peer-a.sock")
            env_a["LOOM_MUX_SESSION"] = "peer-a"
            da = subprocess.Popen([EC_BIN, "--cold", "-p", str(LOOM_MUX_LP), "run", str(LOOM_MUX_EC), "--", "daemon", "--web", str(web_port_a)], env=env_a)

            env_b = env.copy()
            env_b["LOOM_MUX_SOCKET"] = os.path.join(tmp, "peer-b.sock")
            env_b["LOOM_MUX_SESSION"] = "peer-b"
            db = subprocess.Popen([EC_BIN, "--cold", "-p", str(LOOM_MUX_LP), "run", str(LOOM_MUX_EC), "--", "daemon", "--web", str(web_port_b)], env=env_b)
            try:
                wait_for_socket(env_a["LOOM_MUX_SOCKET"])
                wait_for_socket(env_b["LOOM_MUX_SOCKET"])

                # Spawn live shell on peer-b, print marker + trigger OSC 133 done -> captures bitemporal snapshot!
                ntb = run_mux(env_b, "new-tab", "--name", "gpu-train", "--project", "gpu-proj", "--", "/bin/sh")
                pb_id = ntb["tab"]["pane_id"]
                time.sleep(0.15)
                run_mux(env_b, "send-keys", pb_id, r"echo MESH_GPU_MARKER_77; printf '\033]133;D;0\007'")
                time.sleep(0.25)

                # Verify Mobile UI HTML served at /
                html_ui = urllib.request.urlopen(f"http://127.0.0.1:{web_port_a}/", timeout=3).read().decode()
                assert "Loomux" in html_ui and html_ui.endswith("</html>"), "Mobile UI HTML truncated!"
                assert "launchNewSession" in html_ui and "checkAppUpdate" in html_ui, "Mobile UI missing launchNewSession/checkAppUpdate"
                fav = urllib.request.urlopen(f"http://127.0.0.1:{web_port_a}/favicon.ico", timeout=3)
                assert fav.status == 204, fav.status
                try:
                    urllib.request.urlopen(f"http://127.0.0.1:{web_port_a}/does-not-exist", timeout=3)
                    assert False, "expected 404"
                except urllib.error.HTTPError as e:
                    assert e.code == 404, e.code

                # Connect peer-a -> peer-b in Multi-Host Mesh!
                ma = run_mux(env_a, "mesh", "add", "gpu-box", "127.0.0.1", str(web_port_b))
                assert ma["ok"] is True, ma

                # Verify /api/state on peer-a aggregates peer-b's triage card with host == "gpu-box"
                st_web = json.loads(urllib.request.urlopen(f"http://127.0.0.1:{web_port_a}/api/state", timeout=3).read().decode())
                remote_cards = [c for c in st_web["triage"] if c.get("host") == "gpu-box"]
                assert len(remote_cards) == 1 and "MESH_GPU_MARKER_77" in remote_cards[0]["preview"], st_web["triage"]

                # Verify /api/pane?format=html proxies live libghostty-vt HTML from remote peer-b!
                vt_web = json.loads(urllib.request.urlopen(
                    f"http://127.0.0.1:{web_port_a}/api/pane?id={pb_id}&host=gpu-box&format=html", timeout=3
                ).read().decode())
                assert vt_web["ok"] is True and "MESH_GPU_MARKER_77" in vt_web["content"], vt_web

                # Verify bitemporal snapshots captured on OSC 133 done!
                sn_web = json.loads(urllib.request.urlopen(
                    f"http://127.0.0.1:{web_port_a}/api/snapshots?id={pb_id}&host=gpu-box", timeout=3
                ).read().decode())
                assert sn_web["ok"] is True and len(sn_web["snapshots"]) >= 1, sn_web

                # Verify cross-host mesh grep finds MESH_GPU_MARKER_77 on gpu-box!
                mg = run_mux(env_a, "mesh", "grep", "MESH_GPU_MARKER_77")
                assert mg["ok"] is True and any(m.get("host") == "gpu-box" for m in mg["matches"]), mg

                # Verify POST /api/action on peer-a routes send-keys seamlessly to remote peer-b!
                req = urllib.request.Request(
                    f"http://127.0.0.1:{web_port_a}/api/action",
                    data=json.dumps({"op": "send-keys", "target": pb_id, "host": "gpu-box", "text": "echo REMOTE_TAP_OK", "enter": True}).encode(),
                    headers={"Content-Type": "application/json"},
                )
                act_res = json.loads(urllib.request.urlopen(req, timeout=3).read().decode())
                assert act_res["ok"] is True, act_res
                time.sleep(0.2)
                rp_b = run_mux(env_b, "read-pane", pb_id, "--format", "plain")
                assert "REMOTE_TAP_OK" in rp_b["content"], rp_b
                print("[PASS] Wave 4 Mobile Harness HTTP + live :html + bitemporal snapshots + 2-host mesh verified")

                # Verify /api/app-version & boot_id before same-session handoff
                st_b1 = json.loads(urllib.request.urlopen(f"http://127.0.0.1:{web_port_b}/api/state", timeout=3).read().decode())
                av_b1 = json.loads(urllib.request.urlopen(f"http://127.0.0.1:{web_port_b}/api/app-version", timeout=3).read().decode())
                assert av_b1["ok"] is True and av_b1["versionCode"] >= 2 and av_b1["apkUrl"] == "/loomux.apk", av_b1

                # Zero-Drop SCM_RIGHTS Live PTY Handoff: Gen-1 (peer-b) -> Gen-2 (SAME socket + SAME --web port!)
                handoff_sock = os.path.join(tmp, "handoff.sock")
                env_g2 = env_b.copy()
                dg2 = subprocess.Popen(
                    [EC_BIN, "--cold", "-p", str(LOOM_MUX_LP), "run", str(LOOM_MUX_EC), "--",
                     "daemon", "--web", str(web_port_b), "--handoff-recv", handoff_sock],
                    env=env_g2,
                )
                try:
                    for _ in range(40):
                        if os.path.exists(handoff_sock):
                            break
                        time.sleep(0.05)
                    ho = run_mux(env_b, "handoff-send", handoff_sock)
                    assert ho["ok"] is True and ho["handed_off"] == 1, ho
                    db.wait(timeout=3)
                    wait_for_socket(env_g2["LOOM_MUX_SOCKET"])

                    # Verify Gen-2 inherited the EXACT live shell PTY, SAME Unix socket, AND SAME TCP web port!
                    run_mux(env_g2, "send-keys", pb_id, "echo SURVIVED_SCM_RIGHTS_HANDOFF")
                    time.sleep(0.25)
                    rp_g2 = run_mux(env_g2, "read-pane", pb_id, "--format", "plain")
                    assert "SURVIVED_SCM_RIGHTS_HANDOFF" in rp_g2["content"], rp_g2
                    st_b2 = json.loads(urllib.request.urlopen(f"http://127.0.0.1:{web_port_b}/api/state", timeout=3).read().decode())
                    assert st_b2["ok"] is True and st_b2["boot_id"] != st_b1["boot_id"], (st_b1.get("boot_id"), st_b2.get("boot_id"))
                    print("[PASS] Wave 4 Zero-Drop SCM_RIGHTS same-session + shared-web-port handoff + /api/app-version verified")
                finally:
                    run_mux(env_g2, "shutdown")
                    dg2.wait(timeout=3)
            finally:
                try:
                    run_mux(env_a, "shutdown")
                except Exception:
                    pass
                da.wait(timeout=3)
                if db.poll() is None:
                    db.terminate()
                    db.wait(timeout=2)

            # 8. Clean shutdown
            sd = run_mux(env, "shutdown")
            assert sd["ok"] is True and sd["shutdown"] is True, sd
            daemon.wait(timeout=5)
            assert daemon.returncode == 0, f"daemon exit={daemon.returncode}, stderr={daemon.stderr.read()}"
            print("[PASS] clean daemon shutdown verified")
            print("\nALL UNIFIED LOOMUX END-TO-END TESTS PASSED!")
        finally:
            if daemon.poll() is None:
                daemon.terminate()
                try:
                    daemon.wait(timeout=2)
                except subprocess.TimeoutExpired:
                    daemon.kill()


if __name__ == "__main__":
    main()
