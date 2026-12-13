"""Check native sidebar gestures against the private Sway created by run-task-desktop."""

import hashlib
import json
import os
import socket
import struct
import subprocess as sp
import sys
import time
from pathlib import Path

out = Path(sys.argv[1])
rt = Path(os.environ["XDG_RUNTIME_DIR"])
key = hashlib.sha256(os.environ["LOOM_MUX_SOCKET"].encode()).hexdigest()[:16]
mux = os.environ["LOOM_MUX_BIN"]


def state():
    with socket.socket(socket.AF_UNIX) as conn:
        conn.settimeout(30)
        conn.connect(str(rt / f"loom-workspace-delta-{key}.sock"))
        conn.sendall(b"(task-windows)\n")
        return json.loads(conn.makefile().readline())


def until(predicate):
    for _ in range(280):
        try:
            current = state()
            if predicate(current):
                return current
        except (FileNotFoundError, ConnectionRefusedError):
            pass
        time.sleep(0.15)
    raise AssertionError(state())


def sway(*args):
    return sp.check_output(["swaymsg", *args])


# The virtual pointer is bound only to this test's headless Wayland seat.
pointer = socket.socket(socket.AF_UNIX)
pointer.settimeout(4)
pointer.connect(str(rt / os.environ["WAYLAND_DISPLAY"]))


def send(obj, opcode, *args):
    body = b""
    for arg in args:
        if isinstance(arg, bytes):
            body += struct.pack("I", len(arg) + 1) + arg + bytes(4 - len(arg) % 4)
        else:
            body += struct.pack("I", arg)
    pointer.sendall(struct.pack("II", obj, ((len(body) + 8) << 16) | opcode) + body)


def click(x, y):
    send(5, 1, 10, x, y, 1440, 900)
    send(5, 4)
    time.sleep(0.12)
    for down in (1, 0):
        send(5, 2, 30 - down, 272, down)
        send(5, 4)
        time.sleep(0.1)


send(1, 1, 2)
send(1, 0, 3)
stream = pointer.makefile("rb")
while True:
    obj, header = struct.unpack("II", stream.read(8))
    data = stream.read((header >> 16) - 8)
    if obj == 3:
        raise RuntimeError("Sway did not advertise a virtual pointer")
    if obj == 2 and b"zwlr_virtual_pointer_manager_v1" in data:
        send(
            2,
            0,
            struct.unpack_from("I", data)[0],
            b"zwlr_virtual_pointer_manager_v1",
            1,
            4,
        )
        send(4, 0, 0, 5)
        break

start = until(lambda s: s["attached"] and len(s["windows"]) == 1)
assert start["windows"][0]["app"] == "loom-p1"
assert start["sidebar"] == 268
for scale in (1, 1.5, 2):
    w, h = int(1440 * scale), int(900 * scale)
    sway(f"output HEADLESS-1 mode {w}x{h} scale {scale}")
    until(lambda s, size=(w, h, scale): (s["width"], s["height"], s["scale"]) == size)
    time.sleep(1.3)
    click(45, 26)
    until(lambda s: not s["sidebar"])
    click(45, 26)
    until(lambda s, width=int(268 * scale): s["sidebar"] == width)
    sp.run(["grim", str(out / f"workspace-{scale}.png")], check=True)

click(75, 175)
second = until(
    lambda s: any(w["app"] == "loom-p2" and w["focused"] for w in s["windows"])
)
assert second["current"] != start["current"]
cfg = Path(os.environ["XDG_CONFIG_HOME"]) / "loom-mux/wm.ec"
cfg.parent.mkdir(parents=True, exist_ok=True)
cfg.write_text("{:capture-shortcuts true}")
sp.run([mux, "desktop", "reload"], check=True)
until(lambda s: s["capturing"])
cfg.write_text(
    '{:sidebar {:width 300} :apps [{:label "Scratch" :argv ["foot" "-T" "Scratch" "/bin/sh"]}]}'
)
sp.run([mux, "desktop", "reload"], check=True)
until(lambda s: s["sidebar"] == 600 and not s["capturing"])
click(1380, 23)
click(1250, 78)
extra = until(lambda s: any(w["title"] == "Scratch" for w in s["windows"]))
assert all(
    w["owner"] == second["current"] for w in extra["windows"] if w["title"] == "Scratch"
)
click(85, 112)
until(lambda s: s["current"] == start["current"])
assert sway("-t", "get_tree").count(b'"app_id": "loom-workspace-') == 1
assert len(state()["windows"]) == 3
if os.environ.get("LOOM_TEST_CHROMIUM") == "1":
    # The dedicated Web action works even with a custom apps menu.
    def browsers(s):
        return [
            w for w in s["windows"] if "chromium" in w["app"] and w["bufferScale"] == 2
        ]

    click(1315, 26)
    current = until(lambda s: len(browsers(s)) == 1)
    first = browsers(current)[0]
    assert first["owner"] == start["current"]
    sp.run([mux, "desktop", "run", "p2", "chromium", "about:blank"], check=True)
    # A hidden session's new window is configured on selection.
    click(75, 175)
    current = until(lambda s: len(browsers(s)) == 2)
    assert {w["owner"] for w in browsers(current)} == {
        start["current"],
        second["current"],
    }
    assert len({w["pid"] for w in browsers(current)}) == 2
    click(85, 112)
    until(lambda s: any(w["pid"] == first["pid"] and w["focused"] for w in browsers(s)))
    assert sway("-t", "get_tree").count(b'"app_id": "loom-workspace-') == 1
    sp.run(["grim", str(out / "browser-2x.png")], check=True)
    print("Two session-owned 2x Chromium clients and focus restoration passed")


from desktop_keys import keys

keys("mod-15")
until(lambda s: s.get("panel") == "overview")
time.sleep(0.5)
sp.run(["grim", str(out / "overview.png")], check=True)
keys(31, 24, 22, 20, 35)
until(lambda s: s.get("query") == "south")
keys(28)
until(lambda s: s["current"] == second["current"])
click(230, 78)
until(lambda s: s.get("panel") == "search")
time.sleep(0.5)
sp.run(["grim", str(out / "search.png")], check=True)
keys(49, 24, 19, 20, 35)
until(lambda s: s.get("query") == "north")
keys(28)
until(lambda s: s["current"] == start["current"])
# A project starts one real pane and one extra GUI process. A second
# invocation returns to the same project instead of spawning duplicates.
cfg.write_text(
    '{:projects [{:name "Orbit" :directory "'
    + str(out)
    + '" :layout "tile" :command ["/bin/sh"] :apps [["foot" "-T" "Orbit editor" "/bin/sh"]]}]}'
)
sp.run([mux, "desktop", "reload"], check=True)


def orbit():
    keys("mod-25")
    until(lambda s: s.get("panel") == "search")
    keys(24, 19, 48, 23, 20)
    until(lambda s: s.get("query") == "orbit")
    keys(28)
    return until(
        lambda s: (
            not s.get("panel")
            and any(
                w["title"] == "Orbit editor" and w["owner"] == s["current"]
                for w in s["windows"]
            )
        )
    )


project = orbit()
assert project["current"] not in (start["current"], second["current"])
until(lambda s: len([w for w in s["windows"] if w["owner"] == project["current"]]) == 2)
click(72, 110)
until(lambda s: s["current"] == start["current"])
restored = orbit()
assert restored["current"] == project["current"]
assert len([w for w in restored["windows"] if w["owner"] == project["current"]]) == 2
print("Overview, keyboard search and project reuse passed")
sp.run(["git", "init", "-q", str(out)], check=True)
(out / "test file.txt").write_text("Loom workspace fixture")
sp.run(["git", "-C", str(out), "add", "--", "test file.txt"], check=True)
keys("mod-25")
until(lambda s: s.get("panel") == "search")
keys(53, 33, 23, 38, 18)
until(lambda s: s.get("query") == "/file")
for _ in range(60):
    with socket.socket(socket.AF_UNIX) as hit:
        hit.connect(str(rt / f"loom-workspace-delta-{key}.sock"))
        hit.sendall(b"(hit 0 0)\n")
        if b"test file.txt" in hit.makefile("rb").readline():
            break
    time.sleep(0.2)
else:
    raise AssertionError("No file result")
keys(28)
until(
    lambda s: any(
        w["owner"] == project["current"] and "test file.txt" in w["title"]
        for w in s["windows"]
    )
)
print("Tracked file opened in project")
if os.environ.get("LOOM_TEST_ECVM") == "1":
    config = Path(__file__).resolve().parents[1] / "examples/ecvm/project/ecvm.ec"
    sp.run([mux, "desktop", "vm", "p1", str(config), "galculator"], check=True)
    click(76, 115)
    until(
        lambda s: any(
            "galculator" in w["title"] and w["owner"] == start["current"]
            for w in s["windows"]
        )
    )
    # The GTK surface can map before the first guest frame. Check for
    # Galculator's light keypad in the right-hand column, even under load.
    for _ in range(20):
        time.sleep(1)
        ppm = sp.check_output(["grim", "-t", "ppm", "-"])
        _, dimensions, _, pixels = ppm.split(b"\n", 3)
        width, height = map(int, dimensions.split())
        samples = [
            pixels[(y * width + x) * 3]
            for y in range(height // 3, 2 * height // 3, 20)
            for x in range(7 * width // 10, 9 * width // 10, 20)
        ]
        if sum(v > 190 for v in samples) > len(samples) // 2:
            break
    else:
        raise AssertionError("Guest mapped without a visible keypad")
    keys(5, 3)
    time.sleep(1)
    sp.run(["grim", str(out / "guest.png")], check=True)
    print("Guest tile mapped in original session")
pointer.close()
print(
    "One workspace, sidebar input at 1x, 1.5x and 2x, session ownership and Enchant reload passed"
)
