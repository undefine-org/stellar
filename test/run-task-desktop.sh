#!/usr/bin/env bash
# Pass the packaged loom-mux executable. Uses a private daemon and headless
# output, plus real waypipe, user units, foot and keyboard events.
set -euo pipefail
export LOOM_MUX_BIN="${1:?pass the absolute path to the packaged loom-mux}"
[[ -x $LOOM_MUX_BIN ]]
out=$(mktemp -d /tmp/loom-windows.XXXXXXXX)
export LOOM_MUX_SESSION="test-${out##*.}" LOOM_MUX_SOCKET="$out/mux.sock"
export STELLAR_SOCKET="$LOOM_MUX_SOCKET" STELLAR_SESSION="$LOOM_MUX_SESSION" LOOM_MUX_WEB_PORT=0 LOOM_MUX_INBOX_MOCK=1
unset STELLAR_INIT LOOM_MUX_INIT STELLAR_CLEAN STELLAR_PROFILE LOOM_JOBS_STATE LOOM_JOBS_FILE
export SHELL=/bin/sh
lm() { "$LOOM_MUX_BIN" "$@"; }
pids=()
cleanup() {
  lm desktop stop 2>/dev/null || true
  lm desktop stop p1 2>/dev/null || true
  lm desktop stop p2 2>/dev/null || true
  kill "${pids[@]}" 2>/dev/null || true
}
trap cleanup EXIT
mkdir "$out/home"
HOME="$out/home" "$LOOM_MUX_BIN" daemon >"$out/daemon.log" 2>&1 &
pids+=($!)
for _ in {1..100}; do [[ -S $LOOM_MUX_SOCKET ]] && break; sleep .1; done
lm new-tab --name North --cwd "$out" -- /bin/sh
lm new-tab --name South --cwd "$out" -- /bin/sh
cat >"$out/config" <<CFG
output HEADLESS-1 mode 2180x900
default_border pixel 2
xwayland disable
exec echo \$WAYLAND_DISPLAY > $out/host
CFG
unset SWAYSOCK WAYLAND_DISPLAY
WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 sway -c "$out/config" >"$out/sway.log" 2>&1 &
pids+=($!)
export SWAYSOCK="$XDG_RUNTIME_DIR/sway-ipc.$UID.$!.sock"
for _ in {1..100}; do [[ -s $out/host ]] && break; sleep .1; done
WAYLAND_DISPLAY=$(cat "$out/host")
export WAYLAND_DISPLAY

connect() {
  waypipe --socket "$out/wp$1" client >"$out/client$1.log" 2>&1 &
  pids+=($!)
  sleep .5
  env -u WAYLAND_DISPLAY waypipe --socket "$out/wp$1" server -- "$LOOM_MUX_BIN" desktop attach p1 p2 >"$out/view$1.log" 2>&1 &
  pids+=($!)
  for _ in {1..60}; do
    if [[ $(lm desktop status | grep -c 'loom-p[12] ') == 2 ]] &&
       [[ $(swaymsg -t get_tree | grep -c '"app_id": "loom-task-') == 2 ]]; then return; fi
    sleep .2
  done
  cat "$out/view$1.log" >&2
  return 1
}

# The default is one native workspace. Keep the separate-window path
# covered too, with the same two PTYs.
export XDG_CONFIG_HOME="$out/settings"
export XDG_DATA_HOME="$out/data"
swaymsg 'output HEADLESS-1 mode 1440x900 scale 1; default_border none'
waypipe --socket "$out/wp" client >"$out/client.log" 2>&1 &
pids+=($!)
sleep .5
env -u WAYLAND_DISPLAY waypipe --socket "$out/wp" server -- "$LOOM_MUX_BIN" desktop >"$out/view.log" 2>&1 &
pids+=($!)
python3 "$(dirname "$0")/workspace_check.py" "$out"
lm desktop stop
swaymsg 'output HEADLESS-1 mode 2180x900 scale 1'
connect 1
# A regular TUI client and a pinned viewport coexist. A stale PID must
# never deliver input to a replacement pane.
python3 - <<'CHECK'
import json, os, socket

def request(op, **args):
    conn = socket.socket(socket.AF_UNIX)
    conn.settimeout(4)
    conn.connect(os.environ["LOOM_MUX_SOCKET"])
    conn.sendall((json.dumps(dict(op=op, **args)) + "\n").encode())
    return conn, json.loads(conn.makefile().readline())

client, _ = request("attach", rows=24, cols=90, work=True)
_, status = request("status")
pane = next(p for t in status["tabs"] for p in t["panes"] if p["id"] == "p1")
assert status["client_attached"]
_, frame = request("desktop-pane", target="p1", pid=pane["pid"], rows=50, cols=180)
assert frame["ok"] and "ansi" in frame
_, stale = request("desktop-pane", target="p1", pid=-1, data="eA==")
assert not stale["ok"]
_, after = request("status")
assert after["client_attached"] and after["active_tab"] == status["active_tab"]
assert after["rows"] == 24 and after["cols"] == 90
client.close()
CHECK
swaymsg '[title="^South.*Loom"] focus'
sleep .5
wtype -d 12 -k Shift_L 'echo "$WAYLAND_DISPLAY" > typed' -k Return
sleep .5
grep '^wayland-loom-task-' "$out/typed"
lm read-pane p2 | grep 'typed'
if lm read-pane p1 | grep -q 'typed'; then exit 1; fi
lm desktop run p1 foot -T Extra /bin/sh
sleep 1
lm desktop status | tee "$out/before" | grep Extra
grim "$out/attached.png"
# Close only the host windows. PTYs and extra apps must survive.
swaymsg '[app_id="^loom-task-"] kill'
sleep 1
[[ $(lm desktop status | grep -c parked) == 2 ]]
connect 2
sleep .5
lm desktop status > "$out/after"
diff -u "$out/before" "$out/after"
grim "$out/reconnected.png"
lm desktop stop p1
lm desktop status | grep 'loom-p2 '
lm read-pane p1 | grep '"ok":true'
lm send-keys p2 exit
sleep .6
gui=$(lm desktop status | awk '/^gui-/ {print $1; exit}')
[[ -n $gui ]]
lm desktop stop "$gui"
echo "Passed. Screenshots in $out"
