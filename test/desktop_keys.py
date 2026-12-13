"""Send physical evdev events to the private Sway seat with a standard keymap.
wtype remaps characters onto arbitrary codes, which bypasses WM bindings.
"""

import os
import socket
import struct
import time

s = socket.socket(socket.AF_UNIX)
s.connect(os.path.join(os.environ["XDG_RUNTIME_DIR"], os.environ["WAYLAND_DISPLAY"]))


def msg(i, op, *args):
    data = b"".join(
        struct.pack("I", v)
        if isinstance(v, int)
        else struct.pack("I", len(v) + 1) + v + bytes(4 - len(v) % 4)
        for v in args
    )
    s.sendall(struct.pack("II", i, (8 + len(data)) << 16 | op) + data)


msg(1, 1, 2)
msg(1, 0, 3)
stream = s.makefile("rb")
while True:
    obj, header = struct.unpack("II", stream.read(8))
    data = stream.read((header >> 16) - 8)
    if obj == 3:
        break
    for iface, number in [(b"zwp_virtual_keyboard_manager_v1", 4), (b"wl_seat", 5)]:
        if obj == 2 and iface + b"\0" in data:
            msg(2, 0, struct.unpack_from("I", data)[0], iface, 1, number)
msg(4, 0, 5, 6)
keymap = b"""xkb_keymap {
 xkb_keycodes { include "evdev+aliases(qwerty)" };
 xkb_types { include "complete" };
 xkb_compatibility { include "complete" };
 xkb_symbols { include "pc+us+inet(evdev)" };
};\0"""
fd = os.memfd_create("keys")
os.write(fd, keymap)
s.sendmsg(
    [struct.pack("IIII", 6, 16 << 16, 1, len(keymap))],
    [(socket.SOL_SOCKET, socket.SCM_RIGHTS, struct.pack("i", fd))],
)
time.sleep(0.3)


def keys(*codes):
    for event in map(str, codes):
        mod = event.startswith("mod-")
        if mod:
            msg(6, 1, 10, 125, 1)
            msg(6, 2, 64, 0, 0, 0)
        code = int(event.removeprefix("mod-"))
        msg(6, 1, 20, code, 1)
        msg(6, 1, 30, code, 0)
        if mod:
            msg(6, 1, 40, 125, 0)
            msg(6, 2, 0, 0, 0, 0)
        time.sleep(0.09)
