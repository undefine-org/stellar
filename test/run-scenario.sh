#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
ec=${EC:-${LOOM_TUI_EC:-$(command -v enchant-native)}}
home=$(mktemp -d)
trap 'rm -rf "$home"' EXIT
env -i PATH="$PATH" HOME="$home" USER=fixture SHELL=/bin/sh LOOM_MUX_INBOX_MOCK=1 \
  LOOM_TEST_ONLY="${1:-boot}" LOOM_TUI_EC="$ec" LOOMUX_LIBGHOSTTY_VT="$LOOMUX_LIBGHOSTTY_VT" \
  "$ec" --cold -p test run test/loom_mux_test.ec
