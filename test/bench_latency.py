"""Measure attached input to matching VT frame on a private daemon and real PTY.

Run with LOOM_TUI_EC=/path/to/enchant-native python3 test/bench_latency.py 12
for 12 simultaneous 50 Hz writers. Omit the count for a quiet shell.
"""
import base64
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import sys
import tempfile
import time

from test_loom_mux import LIBGHOSTTY, LOOM_MUX_DIR, LOOM_MUX_EC, wait_for_socket


def connect(path, **msg):
    sock = socket.socket(socket.AF_UNIX)
    sock.settimeout(3)
    sock.connect(path)
    sock.sendall(json.dumps(msg).encode() + b"\n")
    return sock


def measure(root, workers):
    path = str(root / "mux.sock")
    (root / "stellar").mkdir()
    (root / "stellar/core").symlink_to(LOOM_MUX_DIR)
    (root / "ec").mkdir()
    (root / "ec/harness.ec").symlink_to(LOOM_MUX_DIR / "harness.ec")
    # Avoid inheriting an enclosing mux's systemd notification socket,
    # inbox, agent credentials or init scripts.
    env = dict(HOME=str(root), LOOM_MUX_SOCKET=path, SHELL="/bin/sh",
               LOOMUX_LIBGHOSTTY_VT=LIBGHOSTTY, LOOM_MUX_WEB_PORT="0",
               DEEPSEEK_BASE_URL="http://127.0.0.1:1/disabled",
               XDG_RUNTIME_DIR=str(root), PATH="/bin", TERM="xterm-256color")
    ec = shutil.which(os.environ.get("LOOM_TUI_EC", "enchant-native"))
    if not ec:
        raise RuntimeError("Set LOOM_TUI_EC to an Enchant Native executable")
    cmd = [os.path.abspath(ec), "--cold", "-p", str(root), "run", str(LOOM_MUX_EC), "--", "daemon"]
    daemon = subprocess.Popen(cmd, env=env, cwd=root)
    try:
        wait_for_socket(path)
        for i in range(workers + 1):
            args = ["-c", "import time\nwhile True: print(time.time(), flush=True); time.sleep(.02)"]
            with connect(path, op="new-tab", name=f"pane{i}", focus=i == workers,
                         cmd="/bin/sh" if i == workers else sys.executable,
                         args=[] if i == workers else args) as rpc:
                with rpc.makefile("rb") as reply:
                    assert json.loads(reply.readline())["ok"]
        with connect(path, type="attach", rows=50, cols=180) as client, client.makefile("rb") as frames:
            time.sleep(.5)
            samples = []
            for i in range(100):
                token = f"x{i:03d}".encode()
                # Ctrl-U clears the shell line without submitting a command.
                data = base64.b64encode(b"\x15" + token).decode()
                start = time.monotonic()
                client.sendall(json.dumps(dict(type="input", data=data)).encode() + b"\n")
                while time.monotonic() - start < 3:
                    if token in base64.b64decode(json.loads(frames.readline())["data"]):
                        break
                else:
                    raise TimeoutError(token)
                samples.append((time.monotonic() - start) * 1000)
                time.sleep(.011)
            samples.sort()
            print(f"{workers} background panes, ms", {p: round(samples[p-1], 2) for p in (50, 95, 99, 100)})
    finally:
        daemon.terminate()
        daemon.wait(timeout=5)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        measure(Path(tmp), int(sys.argv[1]) if len(sys.argv) > 1 else 0)
