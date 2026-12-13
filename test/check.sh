#!/usr/bin/env bash
# Run in the dev shell. Never use an inherited daemon or user's credentials.
set -euo pipefail
cd "$(dirname "$0")/.."
export EC="${EC:-${LOOM_TUI_EC:-$(command -v enchant-native)}}"
export LOOM_TUI_EC="$EC"
export LOOMUX_LIBGHOSTTY_VT="${LOOMUX_LIBGHOSTTY_VT:?use nix develop}"
unset ENCHANT_CORE_BL STELLAR LOOM_MUX_SOCKET LOOM_MUX_SESSION LOOM_MUX_INIT LOOM_MUX_BIN LOOM_MUX_INIT_CMD \
  STELLAR_SOCKET STELLAR_SESSION STELLAR_INIT STELLAR_PROFILE STELLAR_CLEAN \
  STELLAR_MODEL_URL DEEPSEEK_BASE_URL TEAM_MACHINE_URL NOTIFY_SOCKET TEST_ECVM \
  LOOM_JOBS_STATE LOOM_JOBS_FILE LOOMUX_ECVM STELLAR_ECVM_SDK STELLAR_ECVM_HOST ECVM_BUILD_RELEASE ECVM_SESSION
export LOOM_MUX_INBOX_MOCK=1 LOOM_MUX_WEB_PORT=0
"$EC" run research/2612-prism.ec.org
for suite in init work-model rescue motion jobs-engine fleet org-jobs conversation desktop; do
  "test/run-$suite.sh"
done
test/run-tailnet.sh
for scenario in boot osc two-col-rail; do test/run-scenario.sh "$scenario"; done
python3 -m unittest discover -s test -p 'test_*.py'
python3 test/test_desktop_rail.py
python3 test/test_loom_mux.py
if [[ $# -gt 0 ]]; then python3 test/prism.py "$1"; python3 test/engineering.py "$1"; python3 test/release.py "$1"; bash test/tour.sh "$1"; fi
