#!/usr/bin/env bash
cd "$(dirname "$0")/.."
export LOOM_TUI_EC=${LOOM_TUI_EC:-enchant-native}
set -eu
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
git -C "$tmp" init -q
echo '{:name "Test"}' >"$tmp/ecvm.ec"
touch "$tmp/.env" "$tmp/keep"
git -C "$tmp" add .
ECVM_NATIVE_BIN=$LOOM_TUI_EC "$STELLAR_ECVM_SDK/scripts/stage-project" "$tmp/staged" "$tmp/ecvm.ec"
test -f "$tmp/staged/project/keep" && test ! -e "$tmp/staged/project/.env" || exit 1
printf '%s\n' '#!/usr/bin/env bash' 'jq -e "length == 4 and (.[1]|length) == 64 and (.[3]|length) >= 4" >/dev/null' >"$tmp/view"
chmod +x "$tmp/view"
LOOMUX_GUEST_VIEW=$tmp/view timeout 480 bash src/ecvm_workspace/desktop-run "$tmp/ecvm.ec" foot
