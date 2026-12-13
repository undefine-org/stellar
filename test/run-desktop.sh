#!/usr/bin/env bash
# Run the Loomux desktop suite against the source tree (cold, ~1s).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
src="$here/../loom-mux"
root="$(mktemp -d)"
trap 'rm -rf "$root"' EXIT
mkdir -p "$root/stellar/core"
ln -s "$src/desktop.ec" "$root/stellar/core/desktop.ec"
if [[ -z "${EC:-}" ]] && lm="$(command -v loom-mux 2>/dev/null)"; then
  EC="$(grep -o '/nix/store/[^ "}]*/bin/enchant-native' "$(readlink -f "$lm")" | head -1 || true)"
fi
"${EC:-ec}" --cold -p "$root" run "$here/desktop_test.ec"
