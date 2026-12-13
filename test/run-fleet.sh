#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export FLEET_ROOT=$(mktemp -d)
trap 'rm -rf "$FLEET_ROOT"' EXIT
mkdir -p "$FLEET_ROOT/stellar/core"
cp loom-mux/{org_jobs,execution}.ec "$FLEET_ROOT/stellar/core"
"${EC:-enchant-native}" --cold -p "$FLEET_ROOT" run test/fleet.ec
