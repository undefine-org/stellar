#!/usr/bin/env bash
# Run the Loomux jobs engine suite against a stub stellar.core, in a scratch folder.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
src="$here/../loom-mux"
root="$(mktemp -d)"
trap 'rm -rf "$root"' EXIT
mkdir -p "$root/stellar/core" "$root/state" "$root/config"
for f in org_jobs execution jobs; do ln -s "$src/$f.ec" "$root/stellar/core/$f.ec"; done
if [[ -z "${EC:-}" ]] && lm="$(command -v loom-mux 2>/dev/null)"; then
  EC="$(grep -o '/nix/store/[^ "}]*/bin/enchant-native' "$(readlink -f "$lm")" | head -1 || true)"
fi
EC="${EC:-$(command -v enchant-native || command -v ec)}"
export STELLAR_ECVM_SDK="$root/sdk" STELLAR_ECVM_HOST=fixture LOOMUX_ECVM="$root/adapter" HOME="$root/home" LOOM_JOBS_STATE="$root/state" LOOM_JOBS_FILE="$root/config/jobs.ec.org"
ln -s "$(type -P false)" "$root/gh"
export PATH="$root:$PATH"
unset NOTIFY_SOCKET ENCHANT_CORE_BL
"${EC:-ec}" --cold -p "$root" run "$here/jobs_engine_test.ec"
