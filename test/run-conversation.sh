#!/usr/bin/env bash
# Run the pure Loomux conversation suite against the source tree (cold, ~1s).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
src="$here/../loom-mux"
root="$(mktemp -d)"
trap 'rm -rf "$root"' EXIT
mkdir -p "$root/stellar/core"
for f in conversation codex_watch; do ln -s "$src/$f.ec" "$root/stellar/core/$f.ec"; done
# Default to the runtime the installed loom-mux runs on, not whatever `ec` is
# on PATH (a stale dev build once hid an empty-seq sort bug here).
if [[ -z "${EC:-}" ]] && lm="$(command -v loom-mux 2>/dev/null)"; then
  EC="$(grep -o '/nix/store/[^ "}]*/bin/enchant-native' "$(readlink -f "$lm")" | head -1 || true)"
fi
if [[ "${1:-}" == --mem ]]; then
  shift
  "${EC:-ec}" --cold -p "$root" mem --probe "$here/conversation_probe.ec" \
    --warmup 50 --samples 10 --iterations 100 --max-growth live-atoms=0 --max-growth interned-names=0 "$@"
  exit
fi
"${EC:-ec}" --cold -p "$root" run "$here/conversation_test.ec"
