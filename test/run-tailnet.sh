#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/stellar/core"
cp loom-mux/tailnet_sync.ec "$tmp/stellar/core/"
ec=${EC:-${LOOM_TUI_EC:-$(command -v enchant-native)}}
env -i PATH="$PATH" HOME="$tmp" USER=fixture SHELL=/bin/sh LOOM_MUX_INBOX_MOCK=1 \
  LOOM_TUI_EC="$ec" LOOMUX_LIBGHOSTTY_VT="$LOOMUX_LIBGHOSTTY_VT" \
  "$ec" --cold -p test -p "$tmp" run test/tailnet_sync_test.ec
