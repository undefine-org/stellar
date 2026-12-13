"""Attach a real Foot client to a private ECWM with no login manager."""
import json
import os
from pathlib import Path
import re
import socket
import subprocess as sp
import sys
import tempfile
import time

launcher = Path(sys.argv[1]).read_text()


def executable(name):
    return re.search(r'/nix/store/[^ "}]*/bin/' + name + r'(?=[}"])', launcher)[0]


def wait(probe):
    for _ in range(200):
        if probe():
            return
        time.sleep(.05)
    raise RuntimeError('ECWM timeout')


with tempfile.TemporaryDirectory(prefix='stellar-ecwm-') as tmp:
    root = Path(tmp)
    sock = str(root / 'ecwm.sock')
    env = dict(HOME=tmp, XDG_RUNTIME_DIR=tmp, ECWM_SOCKET=sock, WAYLAND_DISPLAY='wayland-1',
               ECWM_VNC_PORT='off', ECWM_WS_PORT='off', SHELL='/bin/sh', PATH=os.environ['PATH'],
               FONTCONFIG_FILE=re.search(r'export FONTCONFIG_FILE=(\S+)', launcher)[1])

    def windows():
        with socket.socket(socket.AF_UNIX) as c:
            c.settimeout(2)
            c.connect(sock)
            c.sendall(b'(task-windows)')
            return json.loads(c.recv(65536))['windows']

    wm = sp.Popen([executable('loom-ecwm')], env=env, cwd=tmp)
    try:
        wait(lambda: Path(sock).is_socket() and (root/'wayland-1').is_socket())
        assert not windows()
        terminal = sp.Popen([executable('foot'), '--app-id=stellar-probe', '/bin/sh', '-c',
                             'echo ready > signal; sleep 15'], cwd=tmp, env=env)
        try:
            wait(lambda: (root/'signal').exists() and windows())
            assert 'stellar-probe' in json.dumps(windows())
        finally:
            terminal.terminate()
            terminal.wait(timeout=5)
        wait(lambda: not windows())
        print('PASS private ECWM compositor and Foot window lifecycle')
    finally:
        wm.terminate()
        wm.wait(timeout=5)
