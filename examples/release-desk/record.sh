#!/usr/bin/env bash
# Use an existing private builder. Never send the checkout or local config.
set -euo pipefail
cd "$(dirname "$0")"
export ECVM_BUILD_HOST=${STELLAR_ECVM_HOST:?set a trusted SSH alias}
sdk=${STELLAR_ECVM_SDK:?select the pinned SDK}
: "${ECVM_BUILD_RELEASE:?stage a private release}"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/project"
python3 stage.py "$stage/project" ../../dist/stellar-11b7d5f8917d.tar.gz
echo '{}' >"$stage/config.json"
"$sdk/scripts/with-workspace" "$stage" "${ECVM_NATIVE_BIN:-enchant-native}" --cold -p "$sdk/src" run record.ec
