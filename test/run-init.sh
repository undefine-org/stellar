#!/usr/bin/env bash
set -euo pipefail
src="$(cd "$(dirname "$0")/../loom-mux" && pwd)"
root="$(mktemp -d)"
trap 'rm -rf "$root"' EXIT
export HOME="$root/home" LOOM_JOBS_STATE="$root/state"
unset LOOM_MUX_INIT LOOM_JOBS_FILE NOTIFY_SOCKET
dir="$HOME/.config/loom-mux"
mkdir -p "$root/stellar/core" "$root/ec" "$dir/sub"
cp -r "$src/../stellar" "$root/"
cp "$src"/*.ec "$root/stellar/core/"
cp -r "$src/../compat/loom" "$root/"
# Exercise the real daemon definitions without starting sockets or PTYs.
sed '/^(main)$/d' "$src/loom_mux.ec" > "$root/check.ec"
cat >> "$root/check.ec" <<'EC'
(defn check-init [v] (when (not v) (throw "init check failed")))
(def dir (config-dir))
(def plain (str dir "/init.ec"))
(def org (str plain ".org"))
(defn check-load []
  (let [r (reload-init!)] (when (not (:ok r)) (throw (str r)))))
(check-init (not (:loaded (reload-init!))))
(def original-ns (ec.env/current-ns))
(ec.io.fs/write org "notes (throw 1)\n#+begin_src sh\n(throw 2)\n#+end_src\n#+begin_src ec\n(ns my.init (:require [stellar.core :as mux] [sub.prefs :as prefs] [stellar.jobs :as jobs] [stellar.workspace :as ws]))\n(prefs/apply!)\n(ws/configure! {:triage {:projects :urgency}})\n(jobs/install! \"sub/tasks.org\")\n#+end_src\n")
(ec.io.fs/write (str dir "/sub/prefs.ec") "(ns sub.prefs (:require [sub.phone :as phone]))\n(defn apply! [] (stellar.core/mobile-forms! phone/form))")
(ec.io.fs/write (str dir "/sub/phone.ec.org") "private notes\n#+begin_src enchant\n(ns sub.phone)\n(def form '(public))\n#+end_src")
(ec.io.fs/write (str dir "/sub/tasks.org") "* PAUSED Demo\n")
(check-load)
(check-init (= :urgency (:projects @*triage-order*)))
(check-init (= original-ns (ec.env/current-ns)))
(check-init (= "(public)" (trim @*mobile-source*)))
(check-init (= (str dir "/sub/tasks.org") (stellar.core.jobs/jobs-file)))
(check-init (= 1 (count (stellar.core.jobs/jobs))))
(check-load)
(check-init (= :urgency (:projects @*triage-order*)))
(check-init (= "(public)" (trim @*mobile-source*)))
(ec.io.fs/write plain "(ns broken.init (:require [missing.preferences]))")
(check-init (not (:ok (reload-init!))))
(check-init (= original-ns (ec.env/current-ns)))
(check-init (some? (get @*watchdogs* :loom-jobs)))
(check-init (= :urgency (:projects @*triage-order*)))
(check-init (= "(public)" (trim @*mobile-source*)))
(ec.io.fs/write plain "(stellar.core/set-triage-order! {:projects :name})")
(check-load)
(check-init (nil? (get @*watchdogs* :loom-jobs)))
(check-init (= :name (:projects @*triage-order*)))
(check-init (= "" @*mobile-source*))
(ec.io.fs/write plain "(ns legacy.init (:require [loom.mux :as old] [loom.mux.jobs :as jobs])) (old/set-triage-order! {:projects :urgency}) (jobs/install! \"sub/tasks.org\")")
(check-load)
(check-init (= :urgency (:projects @*triage-order*)))
(check-init (some? (get @*watchdogs* :loom-jobs)))
(println "Init checks passed")
EC
"${EC:-enchant-native}" --cold -p "$root" run "$root/check.ec"
