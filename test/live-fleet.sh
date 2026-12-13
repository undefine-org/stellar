#!/usr/bin/env bash
# Requires a private staged release and a builder with spare capacity.
set -euo pipefail
cd "$(dirname "$0")/.."
export ECVM_BUILD_HOST=${STELLAR_ECVM_HOST:?set a trusted SSH alias}
sdk=${STELLAR_ECVM_SDK:?select the SDK}
: "${ECVM_BUILD_RELEASE:?stage a private release}"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/project"
touch "$stage/project/task"
echo '{}' >"$stage/config.json"
"$sdk/scripts/with-workspace" "$stage" "${ECVM_NATIVE_BIN:-enchant-native}" --cold -p "$sdk/src" run test/live-fleet.ec -- "${1:-20}" "${2:-10}"
