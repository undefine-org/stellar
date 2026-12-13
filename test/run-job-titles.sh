#!/usr/bin/env bash
set -euo pipefail
src="$(cd "$(dirname "$0")/../loom-mux" && pwd)"
root="$(mktemp -d)"
mkdir -p "$root/stellar/core" "$root/ec" "$root/home"
cp "$src"/*.ec "$root/stellar/core/"
cp "$src/harness.ec" "$root/ec/"
export HOME="$root/home" LOOM_MUX_SOCKET="$root/mux.sock" LOOM_MUX_SESSION=gear-test SHELL=/bin/sh
export LOOM_MUX_WEB_HOST=127.0.0.1 LOOM_MUX_WEB_PORT=0
profile="/etc/profiles/per-user/$USER/bin/loom-mux"
export LOOMUX_LIBGHOSTTY_VT="${LOOMUX_LIBGHOSTTY_VT:-$(grep -o "/nix/store/[^ }]*libghostty-vt.so" "$profile" | head -1)}"
EC="${EC:-$(grep -o "/nix/store/[^ }]*bin/enchant-native" "$profile" | head -1)}"
mux() { "${EC:-enchant-native}" --cold -p "$root" run "$src/loom_mux.ec" -- "$@"; }
mux daemon >"$root/log" 2>&1 &
pid=$!
trap 'mux shutdown >/dev/null || true; wait "$pid" || cat "$root/log"; rm -rf "$root"' EXIT
for i in {1..100}; do [[ -S $LOOM_MUX_SOCKET ]] && break; sleep .1; done
mux eval '(:id (create-tab! "initial" "/bin/sh" [] nil false nil {:job-id "review"}))'
mux auto-rename-tab '⚙ initial' 'automatic'
mux tabs | grep -q '⚙ automatic'
mux rename-tab '⚙ automatic' 'manual' | grep -q '⚙ manual'
mux rename-tab '⚙ manual' '⚙ retained' | grep -q '"⚙ retained"'
mux eval '(tab-title {} "normal")' | grep -qv '⚙'
echo 'Job titles passed'
