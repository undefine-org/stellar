#!/usr/bin/env bash
# Loomux desktop end to end, without a laptop:
#   headless sway (stands in for Interface's session)
#     <- waypipe client/server (what `waypipe ssh work loom-mux desktop` sets up)
#     <- `loom-mux desktop` <- the loom-ecwm user unit <- foot opened with `desktop run`
# Checks: attach, the sidebar shows the Work rail and the stage window opens,
# an app opened from loom-mux shows up, text typed on the "laptop" reaches it,
# the session survives the connection dropping, and a new connection shows it
# again. Screenshots land in $OUT. A private loom-mux daemon (its own HOME and
# socket) stands in for yours, so your sessions and terminal are untouched.
#
#   timeout 300 test/run-desktop-e2e.sh
#
# Tests the legacy desktop rail using the standalone stellar-desktop package.
# Uses the real user manager and $XDG_RUNTIME_DIR with its own desktop
# (LOOMUX_DESKTOP_NAME=e2e: unit loom-ecwm-e2e), stopped at the end; yours is untouched.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/.." && pwd)"
OUT="${OUT:-$(mktemp -d /tmp/loom-desktop-e2e.XXXX)}"
tool() { nix build --no-link --print-out-paths "nixpkgs#$1" | tail -1; }
SWAY="$(tool sway)/bin/sway"; GRIM="$(tool grim)/bin/grim"; FOOT="$(tool foot)/bin/foot"
WTYPE="$(tool wtype)/bin/wtype"; WAYPIPE="$(tool waypipe)/bin/waypipe"
package=$(nix build --no-link --print-out-paths "$repo#stellar-desktop")
export LOOMUX_DESKTOP_TERMINAL="$FOOT"
lm() {
  if [[ $1 == desktop ]]; then shift; timeout 30 "$package/bin/stellar" desktop rail "$@"
  else timeout 30 "$package/bin/stellar" "$@"; fi
}
mkdir -p "$OUT/home/.config/loom-mux"
export LOOMUX_DESKTOP_NAME=e2e LOOM_MUX_BIN="$package/bin/stellar" LOOM_MUX_SOCKET="$OUT/loom.sock" LOOM_MUX_SESSION=e2e HOME="$OUT/home" SHELL=/bin/sh

unset STELLAR_INIT LOOM_MUX_INIT STELLAR_CLEAN STELLAR_PROFILE STELLAR_SESSION LOOM_JOBS_STATE LOOM_JOBS_FILE
export STELLAR_SOCKET="$LOOM_MUX_SOCKET" STELLAR_SESSION=e2e LOOM_MUX_WEB_PORT=0 LOOM_MUX_INBOX_MOCK=1
export XDG_RUNTIME_DIR="/run/user/$(id -u)"
before=$(ls "$XDG_RUNTIME_DIR" | grep '^wayland-[0-9]*$' | sort || true)
printf 'output HEADLESS-1 resolution 1280x800\ndefault_border none\n' > "$OUT/sway.conf"
WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 "$SWAY" -c "$OUT/sway.conf" > "$OUT/sway.log" 2>&1 &
pids=($!)
"$LOOM_MUX_BIN" daemon > "$OUT/daemon.log" 2>&1 &
pids+=($!)
for _ in $(seq 100); do [[ -S $LOOM_MUX_SOCKET ]] && break; sleep 0.1; done
lm new-tab --name e2e-task --project e2e -- /bin/sh >/dev/null
ecwm_rpc() { python3 -c "
import socket,sys; s=socket.socket(socket.AF_UNIX); s.settimeout(3); s.connect('$XDG_RUNTIME_DIR/loom-ecwm-e2e.sock')
s.send(sys.argv[1].encode()); print(s.recv(65536).decode().strip())" "$1"; }
cleanup() { lm desktop stop >/dev/null 2>&1 || true; kill "${pids[@]}" 2>/dev/null || true; }
trap cleanup EXIT
H=""
for _ in $(seq 50); do
  H=$(comm -13 <(echo "$before") <(ls "$XDG_RUNTIME_DIR" | grep '^wayland-[0-9]*$' | sort) | head -1)
  [[ -n "$H" ]] && break; sleep 0.1
done
[[ -n "$H" ]] || { echo "FAIL: sway did not start"; exit 1; }

connect() { # $1: tag — one `waypipe ssh` worth of plumbing, minus ssh
  WAYLAND_DISPLAY=$H "$WAYPIPE" --socket "$OUT/wp-$1.sock" client > "$OUT/wp-$1.log" 2>&1 &
  pids+=($!); client=$!
  sleep 0.5
  (unset WAYLAND_DISPLAY; "$WAYPIPE" --socket "$OUT/wp-$1.sock" server -- \
     "$LOOM_MUX_BIN" desktop rail > "$OUT/attach-$1.log" 2>&1) &
  pids+=($!)
  sleep 4
}
fail=0
expect() { if grep -q -- "$2" <<<"$1"; then echo "ok   $3"; else echo "FAIL $3: $1"; fail=1; fi; }

connect 1
expect "$(cat "$OUT/attach-1.log")" "attached" "loom-mux desktop attaches through waypipe"
sleep 4
expect "$(ecwm_rpc '(hit 0 0)')" ':loom {:act "[a-z]*", :idx 0}' "the sidebar shows the Work rail"
expect "$(ecwm_rpc '(windows)')" ':app "loom-stage"' "the stage window opens beside it"
WAYLAND_DISPLAY=$H "$GRIM" "$OUT/0-sidebar.png"
(cd /tmp && lm desktop run "$FOOT" sh -c "echo in-the-desktop; read l; echo \"\$l\" > '$OUT/typed.txt'; sleep 60") >/dev/null
sleep 3
expect "$(lm desktop status)" "2 windows, shown on" "the program opened from loom-mux is a desktop window"
# wtype's first key switches keyboards and is reported held, not typed: lead with a throwaway.
WAYLAND_DISPLAY=$H "$WTYPE" -k Escape 'typed on interface' -k Return
sleep 1.5
WAYLAND_DISPLAY=$H "$GRIM" "$OUT/1-typed.png"
expect "$(cat "$OUT/typed.txt" 2>/dev/null)" "typed on interface" "keys typed on the host reach the program"
kill "$client"; sleep 2
expect "$(systemctl --user is-active loom-ecwm-e2e.service)" "^active" "the session survives the connection dropping"
connect 2
WAYLAND_DISPLAY=$H "$GRIM" "$OUT/2-reattached.png"
expect "$(lm desktop status)" "2 windows, shown on .*wayland-" "a new connection shows the same session"
echo "screenshots: $OUT"
exit $fail
