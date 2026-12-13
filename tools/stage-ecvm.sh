#!/usr/bin/env bash
# ECVM 0.61.6 uses rsync -a when populating the guest tree. Restore owner
# write permission on source directories before staging from a Nix store.
set -euo pipefail
: "${STELLAR_ECVM_SDK:?select result-sdk/packages/ecvm}"
: "${ECVM_NATIVE_BIN:?select result-runtime/bin/enchant-native}"
export ECVM_BUILD_HOST=${STELLAR_ECVM_HOST:?select a trusted builder}
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cd "$STELLAR_ECVM_SDK/../.."
rsync -aR --chmod=Du+w priv src/{ec,enchant} packages/{auth,datom,ui}/src \
    packages/ecvm enchant-native/init "$tmp/"
# The 0.61.6 ecinit entry points still use the previous Nix namespaces.
sed -i "s/ec\\.dev\\.nix\\./ec.dev.build.nix./" "$tmp"/enchant-native/init/ecinit/{nix,compile}.ec
"$tmp/packages/ecvm/scripts/stage-build"
