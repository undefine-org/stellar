#!/usr/bin/env bash
set -euo pipefail
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
mkdir -p "$root/stellar/core"
cp loom-mux/web_ui.ec "$root/stellar/core/"
echo '(ns stellar.mobile-test (:require [stellar.core.web-ui :as app])) (println (app/render-page))' >"$root/page.ec"
"${EC:-enchant-native}" --cold -p "$root" run "$root/page.ec" >"$root/index.html"
node test/phone.cjs "$root/index.html"
node test/mobile.cjs "$root/index.html"
