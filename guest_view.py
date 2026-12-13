"""Display one ECVM guest in a native Wayland tile, without a listening port."""

import json
import socket
import sys
import threading

import gi
import websocket

gi.require_version("GtkVnc", "2.0")
gi.require_version("Gtk", "3.0")
from gi.repository import GLib, Gtk, GtkVnc


def main():
    url, key, uid, title = json.load(sys.stdin)
    # The guest speaks RFB over WebSocket. Keep both the URL and the
    # connected socket private to this process and its parent.
    ws = websocket.create_connection(
        url.replace("http://", "ws://") + "ws/" + uid + "?" + key,
        timeout=20,
        suppress_origin=True,
        redirect_limit=0,
    )
    ws.settimeout(None)
    viewer, bridge = socket.socketpair()

    def pump(receive, send):
        try:
            while data := receive():
                send(data)
        except (OSError, websocket.WebSocketException):
            pass
        finally:
            try:
                bridge.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
            ws.shutdown()

    GLib.set_prgname("loom-guest")
    window = Gtk.Window(title=title)
    window.set_decorated(False)
    window.set_default_size(980, 720)
    display = GtkVnc.Display.new()
    display.set_scaling(True)
    display.set_keep_aspect_ratio(True)
    display.set_force_size(False)
    display.set_keyboard_grab(False)
    display.set_pointer_grab(False)
    window.add(display)
    window.connect("destroy", lambda *_: Gtk.main_quit())
    display.connect("vnc-disconnected", lambda *_: Gtk.main_quit())
    window.show_all()
    display.grab_focus()
    for args in [
        (ws.recv, bridge.sendall),
        (lambda: bridge.recv(65536), ws.send_binary),
    ]:
        threading.Thread(target=pump, args=args, daemon=True).start()
    if not display.open_fd(viewer.detach()):
        raise RuntimeError("Could not open guest display")
    Gtk.main()


if __name__ == "__main__":
    main()
