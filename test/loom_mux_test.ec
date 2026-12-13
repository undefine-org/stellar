;; Loomux Pure-Enchant End-to-End Scenario Suite
;;
;; Run with:
;;   enchant-native --cold -p test run test/loom_mux_test.ec

(ns stellar.test.mux-suite
  (:require [stellar.test.scenario :as s]
            [stellar.test.mux-harness :as h]))

(defn find-triage-by-name [mobile-proj tab-name]
  (first (filter #(= (get % "tab_name") tab-name)
                 (or (get (:state mobile-proj) "triage") []))))

(defn find-pane-in-tabs [mobile-proj pane-id]
  (first (for [t (or (get (:state mobile-proj) "tabs") [])
               p (or (get t "panes") [])
               :when (= (get p "id") pane-id)]
           p)))

;; ── Scenario 1: Boot, Native Work Tab, init.ec & TUI Top Bar Integrity ───────

(defn run-boot-and-topbar-scenario! []
  (let [world (h/mux-world {:init-ec "(def *test-hook-hits* (atom 0))\n(def-hook! :on-tab-create :test-hit (fn [_] (swap! *test-hook-hits* + 1)))"})
        story
        (s/scenario "Daemon boot, init.ec hooks & top-bar ANSI integrity" {:daemon {} :mobile {}}
          [(s/sees :daemon
             (fn [p _]
               (and (= true (get (:status p) "ok"))
                    (>= (count (:tabs p)) 1)
                    (= "work" (get (first (:tabs p)) "kind"))))
             "Daemon boots with native in-process Work tab")
           (s/does :daemon [:new-tab {:name "shell-check" :cmd "/bin/sh" :args []}])
           (s/wait-ms 200)
           (s/does :daemon [:eval "@*test-hook-hits*"])
           (s/sees :daemon
             (fn [_ ctx] (= "1" (get (:last ctx) "value")))
             "init.ec :on-tab-create hook fired on new tab")
           (s/does :daemon [:eval "(let [wp {:at 100 :due? true}] [(work-poll-ms wp 111) (work-poll-ms wp 120) (work-poll-ms (assoc wp :urgent? true) 100)])"])
           (s/sees :daemon
             (fn [_ ctx] (= "[5 0 0]" (get (:last ctx) "value")))
             "Poll wakes at the frame deadline and immediately for a keyboard echo")
           (s/does :daemon [:eval "(do (reset! *last-proc-poll-ms* 0) (maybe-refresh-pane-processes!) [(empty? @*proc-pending*) (some? (get-in @*state* [:tabs 1 :panes 0 :freeze-sig]))])"])
           (s/sees :daemon
             (fn [_ ctx] (= "[true true]" (get (:last ctx) "value")))
             "An idle shell retains the process scan result and drains the pending queue")
           (s/does :daemon [:eval "(let [p {:harness \"codex\"} footer \"└ tool output\\n──\\n› prompt\\n──\\nGPT\\n← for agents · ? for shortcuts\"] [(detect-prompt-state p (str \"• Working (7m 08s • esc to interrupt) · 2 background terminals running\\n\" footer)) (detect-prompt-state p footer)])"])
           (s/sees :daemon
             (fn [_ ctx] (= "[working ready]" (get (:last ctx) "value")))
             "Codex shortcuts coexist with an interrupt control seven lines up")
           ;; Redefinition discards compiled callers in the pinned runtime.
           ;; Exercise the interpreted path as well as ordinary warm polling.
           (s/does :daemon [:eval "(def *poll-reload-test* 0)"])
           (s/does :daemon [:eval "(dotimes [j 16] (drain-ready-ptys! [-1]))"])
           (s/does :daemon [:eval "(def *poll-reload-test* 1)"])
           (s/does :daemon [:eval (str "(do (dotimes [j 16] (drain-ready-ptys! [-1])) "
                                       "(let [n (ec.atom/live-count)] "
                                       "(dotimes [i 100] (drain-ready-ptys! [-1])) "
                                       "(- (ec.atom/live-count) n)))")])
           (s/sees :daemon
             (fn [_ ctx] (= "0" (get (:last ctx) "value")))
             "Repeated poll batches release their scratch cells")
           (s/does :daemon [:eval "(render-top-bar @*state*)"])
           (s/sees :daemon
             (fn [_ ctx]
               (let [bar (str (get (:last ctx) "value"))]
                 (and (= true (get (:last ctx) "ok"))
                      (not (h/contains-str? bar "38;2;;"))
                      (not (h/contains-str? bar "48;2;;"))
                      (h/contains-str? bar "Alt+x Commands"))))
             "Top bar emits valid RGB ANSI escapes, its hints, and no tab pills")])]
    (s/report-result! (s/run-world story world))))

;; ── Narrow Work tab: the sidebar full screen, then the session full screen ───

(defn run-narrow-sidebar-scenario! []
  (let [world (h/mux-world {})
        value-is (fn [k] (fn [_ ctx] (= k (get (:last ctx) "value"))))
        story
        (s/scenario "Narrow Work tab: sidebar full width, Enter opens a session full width" {:daemon {} :tui {}}
          [(s/does :daemon [:new-tab {:name "alpha-sh" :project "alpha" :cmd "/bin/sh" :args ["-c" "printf 'ALPHA_LIVE\n'; exec /bin/sh"]}])
           (s/does :daemon [:new-tab {:name "beta-sh" :project "beta" :cmd "/bin/sh" :args ["-c" "printf 'BETA_LIVE\n'; exec /bin/sh"]}])
           (s/does :daemon [:new-tab {:name "beta-two" :project "beta" :cmd "/bin/sh" :args ["-c" "printf 'BETA_TWO\n'; exec /bin/sh"]}])
           (s/does :daemon [:focus-tab "t1"])
           (s/wait-ms 250)
           (s/does :tui [:attach-tui 30 80])
           (s/wait-ms 300)
           (s/sees :tui
             (fn [p _]
               (let [t (:plain p)]
                 (and (h/contains-str? t "alpha") (h/contains-str? t "beta")
                      (h/contains-str? t "alpha-sh") (h/contains-str? t "beta-sh") (h/contains-str? t "beta-two")
                      (not (h/contains-str? t "ALPHA_LIVE")))))
             "A narrow Work tab shows projects with their sessions, and no session beside them")
           (s/does :daemon [:eval "(:left-w (work-layout-metrics @*state*))"])
           (s/sees :daemon (value-is "79") "The sidebar takes the whole width")
           (s/does :tui [:tui-send "\r" 300])
           (s/does :daemon [:eval "(get-in @*state* [:work :focus])"])
           (s/sees :daemon (value-is ":stage") "Enter opens the selected session")
           (s/does :daemon [:eval "(:cols (:rect (:pane (work-staged-entry @*state*))))"])
           (s/sees :daemon (value-is "80") "The session uses the full width")
           (s/does :tui [:tui-send "echo NARROW_TYPED_OK\r" 300])
           (s/sees :tui (fn [p _] (h/contains-str? (:plain p) "NARROW_TYPED_OK")) "Typing reaches the session")
           (s/does :tui [:tui-send "\u001b" 250])
           (s/sees :tui (fn [p _] (and (h/contains-str? (:plain p) "beta-two")
                                       (not (h/contains-str? (:plain p) "NARROW_TYPED_OK"))))
             "Esc goes back to the sidebar")
           (s/does :tui [:tui-send "j" 150])
           (s/does :tui [:tui-send "\r" 300])
           (s/does :daemon [:eval "(get-in @*state* [:work :focus])"])
           (s/sees :daemon (value-is ":stage") "j then Enter opens the next session")
           (s/does :daemon [:eval "(render-top-bar @*state*)"])
           (s/sees :daemon (fn [_ ctx] (not (h/contains-str? (str (get (:last ctx) "value")) "alpha-sh")))
             "The top bar carries no tab pills")])]
    (s/report-result! (s/run-world story world))))

;; ── Sessions live in Triage; g jumps; n starts a session in this project ─────

(defn run-jump-and-new-here-scenario! []
  (let [world (h/mux-world {})
        value-is (fn [k] (fn [_ ctx] (let [v (get (:last ctx) "value")]
                                       (when (not= k v) (println (str "       want " k " got " v)))
                                       (= k v))))
        staged-name "(:tab-name (:item (work-staged-entry @*state*)))"
        story
        (s/scenario "New sessions stage in Triage; g + letter jumps; + opens a session in the project" {:daemon {} :tui {}}
          [(s/does :daemon [:new-tab {:name "alpha-sh" :project "alpha" :cmd "/bin/sh" :args []}])
           (s/does :daemon [:new-tab {:name "beta-sh" :project "beta" :cmd "/bin/sh" :args []}])
           (s/does :daemon [:new-tab {:name "gamma-sh" :project "beta" :cmd "/bin/sh" :args []}])
           (s/wait-ms 250)
           (s/does :daemon [:eval "(:kind (active-tab-obj @*state*))"])
           (s/sees :daemon (value-is ":work") "A new session does not open a window: Work stays in front")
           (s/does :daemon [:eval staged-name])
           (s/sees :daemon (value-is "gamma-sh") "The newest session is the one staged")
           (s/does :tui [:attach-tui 30 110])
           (s/wait-ms 300)
           (s/does :tui [:tui-send "\u001b" 250])
           (s/sees :tui (fn [p _] (some #(and (h/contains-str? % "beta") (h/contains-str? % " + ")) (String/split (str (:plain p)) "\n")))
             "The project under the cursor shows +")
           (s/does :tui [:tui-send "g" 250])
           (s/sees :tui (fn [p _] (and (h/contains-str? (:raw p) "\u001b[4m")
                                       (h/contains-str? (:plain p) "JUMP")))
             "g lights each row's letter and the footer says JUMP")
           (s/does :tui [:tui-send "a" 300])
           (s/does :daemon [:eval (str "[" staged-name " (get-in @*state* [:work :focus])]")])
           (s/sees :daemon (value-is "[alpha-sh :stage]") "g a opens alpha-sh")
           (s/does :tui [:tui-send "\u001bg" 250])
           (s/does :daemon [:eval "[(get-in @*state* [:work :focus]) (some? (get-in @*state* [:work :jump]))]"])
           (s/sees :daemon (value-is "[:rail true]") "Alt+g from inside a session opens a jump on the rail")
           (s/does :tui [:tui-send "x" 250])
           (s/does :daemon [:eval "(get-in @*state* [:work :jump])"])
           (s/sees :daemon (value-is "") "A letter no row has closes the jump")
           (s/does :tui [:tui-send "gg" 300])
           (s/does :daemon [:eval staged-name])
           (s/sees :daemon (value-is "gamma-sh") "g g opens gamma-sh")
           (s/does :tui [:tui-send "\u001b" 200])
           (s/does :tui [:tui-send "+" 250])
           (s/does :daemon [:eval "[(:kind (:overlay @*state*)) (:here-cwd (:overlay @*state*)) (:cwd (:pane (work-staged-entry @*state*)))]"])
           (s/sees :daemon (fn [_ ctx] (let [v (str (get (:last ctx) "value"))]
                                         (h/contains-str? v ":new-agent")))
             "+ opens the new-session picker")
           (s/does :tui [:tui-send "\u001b" 200])
           (s/does :tui [:tui-send "\u001b[1;3C" 250])
           (s/does :daemon [:eval (str "[" staged-name " (:kind (active-tab-obj @*state*))]")])
           (s/sees :daemon (fn [_ ctx] (and (not= "[gamma-sh :work]" (get (:last ctx) "value"))
                                            (h/contains-str? (str (get (:last ctx) "value")) ":work")))
             "Alt+→ moves to the next session without leaving Work")
           (s/does :daemon [:focus-tab "beta-sh"])
           (s/does :daemon [:eval (str "[" staged-name " (:kind (active-tab-obj @*state*)) (get-in @*state* [:work :focus])]")])
           (s/sees :daemon (value-is "[beta-sh :work :stage]") "focus-tab stages the session in Triage")])]
    (s/report-result! (s/run-world story world))))

;; ── Triage order: projects by their newest session, settable from init.ec ─────

(defn run-triage-order-scenario! []
  (let [world (h/mux-world {:init-ec "(stellar.core/set-triage-order! {:sessions :opened})"})
        value-is (fn [k] (fn [_ ctx] (let [v (get (:last ctx) "value")]
                                       (when (not= k v) (println (str "       want " k " got " v)))
                                       (= k v))))
        rail "(mapv :tab-name (:visible (work-triage-partition @*state*)))"
        story
        (s/scenario "Triage lists projects by their newest session; init.ec changes the order" {:daemon {}}
          [(s/does :daemon [:new-tab {:name "alpha-sh" :project "alpha" :cmd "/bin/sh" :args []}])
           (s/does :daemon [:new-tab {:name "beta-sh" :project "beta" :cmd "/bin/sh" :args []}])
           (s/does :daemon [:new-tab {:name "beta2-sh" :project "beta" :cmd "/bin/sh" :args []}])
           (s/wait-ms 250)
           (s/does :daemon [:eval "[(:loaded? @*init-status*) @*triage-order*]"])
           (s/sees :daemon (value-is "[true {:sessions :opened}]") "init.ec sets the session order")
           (s/does :daemon [:eval rail])
           (s/sees :daemon (value-is "[beta-sh beta2-sh alpha-sh]") "newest project first, its sessions oldest first")
           (s/does :daemon [:new-tab {:name "alpha2-sh" :project "alpha" :cmd "/bin/sh" :args []}])
           (s/wait-ms 150)
           (s/does :daemon [:eval rail])
           (s/sees :daemon (value-is "[alpha-sh alpha2-sh beta-sh beta2-sh]") "opening a session lifts its project")
           (s/does :daemon [:eval "(do (set-triage-order! {:projects :name :sessions :created}) (mapv :tab-name (:visible (work-triage-partition @*state*))))"])
           (s/sees :daemon (value-is "[alpha2-sh alpha-sh beta2-sh beta-sh]") "set-triage-order! applies at once")
           (s/does :daemon [:eval "(try (set-triage-order! {:projects :bogus}) :accepted (catch _ :refused))"])
           (s/sees :daemon (value-is ":refused") "an unknown order is refused")])]
    (s/report-result! (s/run-world story world))))

;; ── Scenario 2: OSC 133 / OSC 9 Badge FSM & Cross-Pane Grep ──────────────────

(defn run-osc-and-grep-scenario! []
  (let [world (h/mux-world {})
        story
        (s/scenario "OSC 133 (working -> done), OSC 9 (blocked) & grep-panes" {:daemon {} :mobile {}}
          [(s/does :daemon [:new-tab {:name "osc-pane" :cmd "/bin/sh" :args []}])
           (s/wait-ms 250)
           (s/witness :mobile (fn [p _] (get (find-triage-by-name p "osc-pane") "pane_id")) :pid)
           (s/does :daemon [:send-keys "osc-pane" "printf '\\033]133;C\\007LOOM_GREP_NEEDLE_42\\n'" true])
           (s/wait-ms 300)
           (s/sees :mobile
             (fn [p ctx]
               (let [pid (get-in ctx [:witnesses :pid])
                     item (first (filter #(= (get % "pane_id") pid) (or (get (:state p) "triage") [])))]
                 (= "working" (get item "state"))))
             "OSC 133;C marks pane as working")
           (s/does :daemon [:send-keys "osc-pane" "printf '\\033]133;D;0\\007'" true])
           (s/wait-ms 300)
           (s/sees :mobile
             (fn [p ctx]
               (let [pid (get-in ctx [:witnesses :pid])
                     item (first (filter #(= (get % "pane_id") pid) (or (get (:state p) "triage") [])))]
                 (= "done" (get item "state"))))
             "OSC 133;D marks pane as done")
           (s/does :daemon [:send-keys "osc-pane" "printf '\\033]9;Approve tool?\\007'" true])
           (s/wait-ms 300)
           (s/sees :mobile
             (fn [p ctx]
               (let [pid (get-in ctx [:witnesses :pid])
                     item (first (filter #(= (get % "pane_id") pid) (or (get (:state p) "triage") [])))
                     st-s (first (filter #(= (get % "id") pid) (or (get (:status p) "sessions") [])))]
                 (and (= "blocked" (get item "state"))
                      (= true (get st-s "needs_input")))))
             "OSC 9 marks pane blocked and /api/status flags needs_input=true")
           (s/does :daemon [:rpc {:op "grep-panes" :pattern "LOOM_GREP_NEEDLE_42"}])
           (s/sees :daemon
             (fn [_ ctx] (>= (count (or (get (:last ctx) "matches") [])) 1))
             "grep-panes finds needle across libghostty-vt scrollback")])]
    (s/report-result! (s/run-world story world))))

;; ── Scenario 3: Project-Scoped Tab Bar & Saved Layouts ───────────────────────

(defn run-layouts-and-mcp-scenario! []
  (let [world (h/mux-world {})
        story
        (s/scenario "Project filter, saved layouts & capability-gated MCP server" {:daemon {}}
          [(s/does :daemon [:new-tab {:name "alpha-tab" :cmd "/bin/sh" :args [] :project "alpha"}])
           (s/wait-ms 200)
           (s/does :daemon [:project-flt "alpha"])
           (s/sees :daemon
             (fn [p _] (= "alpha" (get (:status p) "project_filter")))
             "Project filter scopes daemon to alpha")
           (s/does :daemon [:layout-save "dev-snap"])
           (s/sees :daemon
             (fn [p _] (some #(= % "dev-snap") (or (get (:layouts p) "layouts") [])))
             "Saved layout dev-snap appears in layout-list")
           (s/does :daemon [:mcp {:jsonrpc "2.0" :id 1 :method "tools/call" :params {:name "loom_mux_status" :arguments {}}}])
           (s/sees :daemon
             (fn [_ ctx] (and (some? (get (:last ctx) "result")) (nil? (get (:last ctx) "error"))))
             "MCP read tool list_panes succeeds by default")
           (s/refused :daemon
             [:mcp {:jsonrpc "2.0" :id 2 :method "tools/call" :params {:name "loom_mux_eval" :arguments {:code "(+ 1 1)"}}}]
             "MCP eval is refused (fail-closed) without explicit opt-in")])]
    (s/report-result! (s/run-world story world))))

;; ── Scenario 4: Live Shell -> Agent /proc Detection ──────────────────────────

(defn run-shell-to-agent-scenario! []
  (let [world (h/mux-world {})
        tmp (:tmp (:inst world))
        fake-claude (str tmp "/bin/claude")
        story
        (s/scenario "Live /proc detection when launching an agent from a shell" {:daemon {} :mobile {}}
          [(s/does :daemon [:mkdir-p (str tmp "/bin")])
           (s/does :daemon [:write-file fake-claude "#!/bin/sh\necho '⠋ Thinking about your code...'\nsleep 5\n" true])
           (s/does :daemon [:new-tab {:name "from-shell" :cmd "/bin/sh" :args []}])
           (s/wait-ms 250)
           (s/witness :mobile (fn [p _] (get (find-triage-by-name p "from-shell") "pane_id")) :pid)
           (s/sees :mobile
             (fn [p ctx]
               (let [pid (get-in ctx [:witnesses :pid])
                     it (first (filter #(= (get % "pane_id") pid) (or (get (:state p) "triage") [])))]
                 (= "shell" (get it "harness"))))
             "Tab starts as a plain shell")
           (s/does :daemon [:send-keys "from-shell" fake-claude true])
           (s/wait-ms 1600)
           (s/sees :mobile
             (fn [p ctx]
               (let [pid (get-in ctx [:witnesses :pid])
                     it (first (filter #(= (get % "pane_id") pid) (or (get (:state p) "triage") [])))]
                 (and (= "claude" (get it "harness"))
                      (= "claude" (get it "fg_proc"))
                      (= "working" (get it "state")))))
             "Shell running claude dynamically promotes harness=claude, fg_proc=claude, state=working")])]
    (s/report-result! (s/run-world story world))))

;; ── Scenario 5: First-Party Open Agent in New Folder + Mobile VT Viewport ────

(defn run-new-folder-and-mobile-vt-scenario! []
  (let [world (h/mux-world {})
        tmp (:tmp (:inst world))
        new-dir (str tmp "/brand-new-agent-folder")
        rule (apply str (repeat 150 "─"))
        long-line (str "MOBILE_FIT_TEST " (apply str (repeat 24 "word ")))
        story
        (s/scenario "Open agent in new folder & mobile VT fit without affecting desktop" {:daemon {} :mobile {}}
          [(s/sees :mobile
             (fn [p _]
               (and (h/contains-str? (:html p) "--vt-palette-0:")
                    (h/contains-str? (:html p) "id=\"nsPath\"")
                    (h/contains-str? (:html p) "toggleVtMode()")
                    (h/contains-str? (:html p) "measureVtViewport()")))
             "Mobile UI ships 16-color VT palette, folder path picker, and viewport fit engine")
           (s/does :daemon [:spawn-proj {:harness "shell" :path new-dir :name "" :yolo true}])
           (s/wait-ms 300)
           (s/sees :mobile
             (fn [p _]
               (let [it (first (filter #(= (get % "cwd") new-dir) (or (get (:state p) "triage") [])))]
                 (and (ec.io.fs/dir? new-dir) (some? it))))
             "spawn-project auto-creates brand-new folder and launches session inside it")
           (s/witness :mobile
             (fn [p _]
               (get (first (filter #(= (get % "cwd") new-dir) (or (get (:state p) "triage") []))) "pane_id"))
             :pid)
           (s/does :daemon [:resize 40 160])
           (s/wait-ms 200)
           (s/does :daemon [:send-keys "shell·brand-new-agent-folder" (str "printf '%s\\n%s\\n' '" rule "' '" long-line "'") true])
           (s/wait-ms 350)
           (s/sees :mobile
             (fn [p ctx]
               (let [pid (get-in ctx [:witnesses :pid])
                     fit (h/http-get-json (:port p) (str "/api/pane?id=" pid "&format=plain&cols=44&rows=24&mode=fit"))
                     full (h/http-get-json (:port p) (str "/api/pane?id=" pid "&format=plain&cols=44&rows=24&mode=full"))
                     fit-lines (String/split (str (or (get fit "content") "")) "\n")
                     max-w (reduce max 0 (map count fit-lines))
                     desk-p (find-pane-in-tabs p pid)]
                 (and (= "fit" (get fit "mode"))
                      (= 44 (get fit "cols"))
                      ;; The new session is staged on the Work tab, so its desktop
                      ;; size is the stage beside the rail; mobile must not change it.
                      (> (get desk-p "cols") 44)
                      (= (get desk-p "cols") (get fit "desktop_cols"))
                      (<= max-w 44)
                      (= "full" (get full "mode"))
                      (= (get desk-p "cols") (get full "cols")))))
             "Mobile fit renders <= 44 cols with clamped rules while the desktop pane keeps its size")])]
    (s/report-result! (s/run-world story world))))

;; ── Scenario 6: Antigravity / TUI Window Resize Debounce & Synchronized Clear ─

(defn run-antigravity-window-resize-scenario! []
  ;; Plain PTY window resizing: sessions only get a window of their own when
  ;; the daemon runs without the Work tab (in Work they sit on the stage).
  (let [world (h/mux-world {:env {"LOOM_MUX_NO_WORK_TAB" "1"}})
        tmp (:tmp (:inst world))
        winch-log (str tmp "/winch.log")
        probe-sh (str tmp "/winch-probe.sh")
        probe-src (str "#!/usr/bin/env bash\n"
                       "trap 'stty size >> " winch-log "' WINCH\n"
                       "stty size > " winch-log "\n"
                       "while true; do sleep 5 & wait $!; done\n")
        story
        (s/scenario "Antigravity & TUI window resize: debounce, no-op guard, clean clear & no-dtach" {:daemon {} :tui {}}
          [(s/does :daemon [:write-file probe-sh probe-src true])
           (s/does :daemon [:new-tab {:name "agy-resize-probe" :cmd probe-sh :args []}])
           (s/wait-ms 250)
           (s/does :tui [:attach-tui 40 120])
           (s/wait-ms 250)
           (s/witness :daemon
             (fn [_ _] (count (filter #(> (count (trim %)) 0) (String/split (str (ec.io.fs/read winch-log)) "\n"))))
             :before-burst)
           (s/does :tui [:tui-clear-raw])
           ;; Simulate a rapid 6-step window drag-resize burst (15ms apart)
           (s/does :tui [:tui-resize 39 115 nil])
           (s/wait-ms 15)
           (s/does :tui [:tui-resize 38 110 nil])
           (s/wait-ms 15)
           (s/does :tui [:tui-resize 37 105 nil])
           (s/wait-ms 15)
           (s/does :tui [:tui-resize 36 100 nil])
           (s/wait-ms 15)
           (s/does :tui [:tui-resize 34 95 nil])
           (s/wait-ms 15)
           (s/does :tui [:tui-resize 32 90 250])
           (s/sees :daemon
             (fn [_ ctx]
               (let [lines (vec (filter #(> (count (trim %)) 0) (String/split (str (ec.io.fs/read winch-log)) "\n")))
                     before (get-in ctx [:witnesses :before-burst])
                     delta (- (count lines) before)
                     last-sz (trim (last lines))]
                 (and (>= delta 1)
                      (<= delta 2)
                      (= last-sz "31 90"))))
             "6-step rapid drag-resize burst coalesces to <= 2 SIGWINCHes and lands at exact 31x90")
           (s/sees :tui
             (fn [p _]
               (and (h/contains-str? (:raw p) "\u001b[?2026h")
                    (h/contains-str? (:raw p) "\u001b[2J")
                    (h/contains-str? (:raw p) "\u001b[?2026l")))
             "Resize redraw uses synchronized clear (DEC 2026 + ED2) so zero ghost cells survive")
           (s/witness :daemon
             (fn [_ _] (count (filter #(> (count (trim %)) 0) (String/split (str (ec.io.fs/read winch-log)) "\n"))))
             :before-noop)
           ;; Duplicate same-size resize must NOT fire a spurious SIGWINCH!
           (s/does :daemon [:resize 32 90])
           (s/wait-ms 150)
           (s/sees :daemon
             (fn [_ ctx]
               (let [now-n (count (filter #(> (count (trim %)) 0) (String/split (str (ec.io.fs/read winch-log)) "\n")))]
                 (= now-n (get-in ctx [:witnesses :before-noop]))))
             "Duplicate same-size resize fires 0 spurious SIGWINCHes")
           (s/sees :daemon
             (fn [_ _]
               (let [src (:src-dir (:inst world))
                     mux-ec (ec.io.fs/read (str src "/loom_mux.ec"))]
                 (h/contains-str? mux-ec "\"--foreground\"")))
             "Native agy sessions launch in the foreground")])]
    (s/report-result! (s/run-world story world))))


;; ── Scenario 7: Agent Running vs Not-Running Status (Offline Cassette, Zero LLM)

(defn run-agent-running-vs-idle-cassette-scenario! []
  (let [world (h/mux-world {})
        tmp (:tmp (:inst world))
        cassette-src (str (:src-dir (:inst world)) "/../test/cassettes/agy_cassette.sh")
        agy-bin (str tmp "/bin/agy")
        story
        (s/scenario "Agent running vs not-running status (offline agy cassette, zero LLM)" {:daemon {} :mobile {} :tui {}}
          [(s/does :daemon [:mkdir-p (str tmp "/bin")])
           (s/does :daemon [:write-file agy-bin (str "#!/usr/bin/env bash\nexec '" cassette-src "'\n") true])
           (s/does :daemon [:new-tab {:name "agy-one" :cmd agy-bin :args []}])
           (s/does :tui [:attach-tui 40 120])
           ;; Wait past a full 1s maybe-refresh-pane-processes! tick while background child is alive
           (s/wait-ms 1250)
           (s/does :tui [:tui-drain 120])
           (s/sees :mobile
             (fn [p _]
               (let [it (find-triage-by-name p "agy-one")]
                 (and (= "agy" (get it "harness"))
                      (= "idle" (get it "state")))))
             "Idle agy at startup (? for shortcuts + live child proc) reports state=idle, NOT working")
           (s/sees :tui
             (fn [p _]
               (let [top-line (str (:plain p))]
                 (and (h/contains-str? top-line "○ agy-one")
                      (not (h/contains-str? top-line "◉ agy-one")))))
             "Triage rail shows hollow ○ (not blue ◉) for idle agent")

           ;; Transition to actively running (8-dot Braille spinner + esc to cancel)
           (s/does :daemon [:send-keys "agy-one" "start" true])
           (s/wait-ms 300)
           (s/does :tui [:tui-drain 120])
           (s/sees :mobile
             (fn [p _] (= "working" (get (find-triage-by-name p "agy-one") "state")))
             "Running agy (Working... + esc to cancel) reports state=working")
           (s/sees :tui
             (fn [p _]
               (let [top-line (str (:plain p))]
                 (h/contains-str? top-line "◉ agy-one")))
             "Triage rail shows ◉ for running agent")

           ;; Transition to blocked waiting for user approval
           (s/does :daemon [:send-keys "agy-one" "block" true])
           (s/wait-ms 300)
           (s/does :tui [:tui-drain 120])
           (s/sees :mobile
             (fn [p _]
               (let [it (find-triage-by-name p "agy-one")]
                 (= "blocked" (get it "state"))))
             "Blocked agy (Allow once / Do you want to proceed?) reports state=blocked")
           (s/sees :tui
             (fn [p _]
               (let [top-line (str (:plain p))]
                 (h/contains-str? top-line "⚡ agy-one")))
             "Triage rail shows ⚡ for blocked agent")

           ;; Resume running then finish turn (prose mentions streaming/thinking, footer is ? for shortcuts)
           (s/does :daemon [:send-keys "agy-one" "start" true])
           (s/wait-ms 250)
           (s/does :daemon [:send-keys "agy-one" "done" true])
           ;; Wait past a full 1s maybe-refresh-pane-processes! tick while child proc is still alive
           (s/wait-ms 1250)
           (s/does :tui [:tui-drain 120])
           (s/sees :mobile
             (fn [p _] (= "done" (get (find-triage-by-name p "agy-one") "state")))
             "Finished agy (? for shortcuts + child proc alive) transitions to state=done and stays done")
           (s/sees :tui
             (fn [p _]
               (let [top-line (str (:plain p))]
                 (and (h/contains-str? top-line "✓ agy-one")
                      (not (h/contains-str? top-line "◉ agy-one")))))
             "Triage rail shows ✓ (not ◉) for finished agent")

           ;; Typing in the finished agent prompt must NOT falsely flip it back to working
           (s/does :daemon [:send-keys "agy-one" "type" true])
           (s/wait-ms 250)
           (s/sees :mobile
             (fn [p _] (= "done" (get (find-triage-by-name p "agy-one") "state")))
             "Typing in a finished agent prompt keeps state=done (no spurious working flip)")

           ;; Side-by-side: second agent running while first is done, then background finishes
           (s/does :daemon [:new-tab {:name "agy-two" :cmd agy-bin :args []}])
           (s/wait-ms 250)
           (s/does :tui [:tui-drain 100])
           (s/does :daemon [:send-keys "agy-two" "start" true])
           (s/wait-ms 250)
           ;; Focus agy-one so agy-two is a background tab
           (s/does :daemon [:focus-tab "agy-one"])
           (s/wait-ms 150)
           (s/does :tui [:tui-drain 150])
           (s/sees :tui
             (fn [p _]
               (let [top-line (str (:plain p))]
                 (and (h/contains-str? top-line "✓ agy-one")
                      (h/contains-str? top-line "◉ agy-two"))))
             "Triage rail simultaneously distinguishes finished agent (✓) from running agent (◉)")
           ;; Background tab agy-two finishes -> top bar must repaint immediately without switching tabs!
           (s/does :daemon [:send-keys "agy-two" "done" true])
           (s/wait-ms 300)
           (s/does :tui [:tui-drain 150])
           (s/sees :tui
             (fn [p _]
               (let [top-line (str (:plain p))]
                 (and (h/contains-str? top-line "✓ agy-one")
                      (h/contains-str? top-line "✓ agy-two"))))
             "Background agent finishing immediately repaints the rail from ◉ to ✓")])]
    (s/report-result! (s/run-world story world))))


;; ── Scenario 8: Display Integrity (Focus Escapes, Narrow Resize, Fast Mobile VT)

(defn run-display-and-mobile-perf-scenario! []
  (let [world (h/mux-world {})
        tmp (:tmp (:inst world))
        big-sh (str tmp "/big-vt.sh")
        big-src (str "#!/usr/bin/env bash\n"
                     "RULE='──────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────'\n"
                     "for i in $(seq 1 120); do\n"
                     "  printf '%s\n' \"$RULE\"\n"
                     "  printf 'Line %03d: Antigravity streaming output with wide padding                                                                                          tail\n' \"$i\"\n"
                     "done\n"
                     "exec /bin/sh\n")
        story
        (s/scenario "Display integrity: focus-escape stripping, narrow resize & sub-250ms mobile VT" {:daemon {} :mobile {} :tui {}}
          [(s/does :daemon [:write-file big-sh big-src true])
           (s/does :daemon [:new-tab {:name "disp-check" :cmd "/bin/sh" :args []}])
           (s/wait-ms 200)
           (s/does :tui [:attach-tui 40 120])
           (s/wait-ms 200)
           ;; Send coalesced Focus-In + command + Focus-Out via TUI client
           (s/does :tui [:tui-send "\u001b[Iecho CLEAN_FOCUS_OK\u001b[O\r" 250])
           (s/witness :mobile (fn [p _] (get (find-triage-by-name p "disp-check") "pane_id")) :pid)
           (s/sees :mobile
             (fn [p ctx]
               (let [pid (get-in ctx [:witnesses :pid])
                     res (h/http-get-json (:port p) (str "/api/pane?id=" pid "&format=plain&mode=full"))
                     txt (str (or (get res "content") ""))]
                 (and (h/contains-str? txt "CLEAN_FOCUS_OK")
                      (not (h/contains-str? txt "[I"))
                      (not (h/contains-str? txt "[O")))))
             "Focus reporting escapes (CSI I / CSI O) are stripped cleanly before forwarding to pane")
           ;; Narrow terminal resize (< 40 cols) must be honored, not clamped at 40
           (s/does :tui [:tui-resize 30 28 280])
           (s/sees :mobile
             (fn [p ctx]
               (let [pid (get-in ctx [:witnesses :pid])
                     pane (find-pane-in-tabs p pid)]
                 ;; The session sits on the narrow Work stage: full width, below its header.
                 (and (= 28 (get pane "cols"))
                      (> (get pane "rows") 20) (<= (get pane "rows") 29))))
             "Narrow terminal resize (30x28) gives the staged pane the full 28 cols without 40-col clipping")
           ;; Restore wide desktop size, then test mobile fit on large 30KB+ VT pane (< 250ms!)
           (s/does :tui [:tui-resize 40 160 220])
           (s/does :daemon [:new-tab {:name "big-vt" :cmd big-sh :args []}])
           (s/wait-ms 450)
           (s/witness :mobile (fn [p _] (get (find-triage-by-name p "big-vt") "pane_id")) :big-pid)
           (s/sees :mobile
             (fn [p ctx]
               (let [pid (get-in ctx [:witnesses :big-pid])
                     t0 (ec.lang.time/system-time :millisecond)
                     res (h/http-get-json (:port p) (str "/api/pane?id=" pid "&format=html&cols=44&rows=28&mode=fit"))
                     dt (- (ec.lang.time/system-time :millisecond) t0)
                     html (str (or (get res "content") ""))]
                 (and (= true (get res "ok"))
                      (= "fit" (get res "mode"))
                      (< dt 250)
                      (h/contains-str? html "Line 120:"))))
             "Mobile /api/pane fit on 30KB wide-rule VT completes in < 250ms without freezing daemon")
           (s/sees :mobile
             (fn [p _]
               (and (h/contains-str? (:html p) "vtInFlight")
                    (h/contains-str? (:html p) "target:openPane.id")
                    (not (h/contains-str? (:html p) "target:openPane.pid"))))
             "Mobile web UI guards against overlapping pollVt fetches and uses openPane.id")])]
    (s/report-result! (s/run-world story world))))


;; ── Scenario 9: Zero-Drop Handoff Preserves Exact Cursor & Ink Layout ────────

(defn run-handoff-cursor-integrity-scenario! []
  (let [world (h/mux-world {})
        inst (:inst world)
        tmp (:tmp inst)
        ink-sh (str tmp "/bin/agy")
        ink-src (str "#!/usr/bin/env bash\n"
                     "stty -echo 2>/dev/null || true\n"
                     "printf '\\033[2J\\033[1;1HHeader\\033[2;1H⣟  Working...\\033[3;1H> \\033[4;1Hesc to cancel\\033[3;3H'\n"
                     "while IFS= read -r cmd; do\n"
                     "  if [ \"$cmd\" = 'finish' ]; then\n"
                     "    printf '\\033[1A\\r\\033[2KDone!\\r\\n\\033[2K> \\r\\n\\033[2K? for shortcuts'\n"
                     "  fi\n"
                     "done\n")
        hsock (str tmp "/handoff.sock")
        story
        (s/scenario "Zero-drop handoff preserves exact cursor row/col & Ink relative redraws" {:daemon {} :mobile {}}
          [(s/does :daemon [:mkdir-p (str tmp "/bin")])
           (s/does :daemon [:write-file ink-sh ink-src true])
           (s/does :daemon [:new-tab {:name "ink-agy" :cmd ink-sh :args []}])
           (s/wait-ms 300)
           (s/sees :mobile
             (fn [p _] (= "working" (get (find-triage-by-name p "ink-agy") "state")))
             "Pre-handoff Ink agy is working with cursor parked at row 3, col 3")
           (s/does :daemon [:spawn-gen2 hsock])
           (s/does :daemon [:rpc {:op "handoff-send" :sock hsock}])
           (s/does :daemon [:wait-sock])
           ;; Now send relative-cursor Ink completion to the handed-off PTY!
           (s/does :daemon [:send-keys "ink-agy" "finish" true])
           (s/wait-ms 300)
           (s/sees :mobile
             (fn [p _]
               (let [it (find-triage-by-name p "ink-agy")
                     pid (get it "pane_id")
                     res (h/http-get-json (:port p) (str "/api/pane?id=" pid "&format=plain&mode=full"))
                     txt (str (or (get res "content") ""))]
                 (and (= "done" (get it "state"))
                      (h/contains-str? txt "Done!")
                      (h/contains-str? txt "? for shortcuts")
                      (not (h/contains-str? txt "Working..."))
                      (not (h/contains-str? txt "esc to cancel")))))
             "Post-handoff relative Ink redraw erases Working.../esc to cancel cleanly and transitions to done")])]
    (s/report-result! (s/run-world story world))))

;; ── Scenario 10: Cross-User Peer Grants, Scope Isolation, Universe of REPLs & Mobile UI ──

(defn run-peer-grants-and-repl-universe-scenario! []
  (let [w-a (h/setup-env! {})
        w-b (h/setup-env! {})
        ok? (atom true)
        claims (atom 0)
        check! (fn [cond? msg]
                 (swap! claims + 1)
                 (when (not cond?)
                   (reset! ok? false)
                   (println (str "  [FAIL] " msg))))]
    (try
      ;; 1. Boot peer-a ("ahmed") with Ora-C tab + private-notes tab
      (h/unix-rpc! (:sock w-a) {:op "new-tab" :name "Ora-C" :project "Ora-C" :cmd "/bin/sh" :args []})
      (h/unix-rpc! (:sock w-a) {:op "new-tab" :name "private-notes" :project "Personal" :cmd "/bin/sh" :args []})
      (ec.runtime.process/sleep 200)

      ;; 2. Unauthenticated peer call with X-Loom-Peer must be denied (403)
      (h/unix-rpc! (:sock w-b) {:op "peer-connect" :name "ahmed" :host "127.0.0.1" :port (:port w-a) :token "bogus-token"})
      (let [bad-eval (h/unix-rpc! (:sock w-b) {:op "mesh-eval" :peer "ahmed" :code "(+ 40 2)"})]
        (check! (= false (get bad-eval "ok")) "Bogus peer token is rejected on remote REPL eval"))

      ;; 3. peer-a creates a scoped grant for othman (scope: Ora-C, preset: full)
      (let [gr (h/unix-rpc! (:sock w-a) {:op "grant-create" :grantee "othman" :preset "full" :scope "Ora-C"})
            tok (get-in gr ["grant" "token"])
            uri (str "loomux://peer?name=ahmed&host=127.0.0.1&port=" (:port w-a) "&token=" tok "&caps=read,write,attach,eval&scope=Ora-C")]
        (check! (and (= true (get gr "ok")) (string? tok) (> (count tok) 10)) "peer-a mints scoped grant token")

        ;; 4. peer-b connects using the loomux://peer?... invite URI
        (let [conn (h/unix-rpc! (:sock w-b) {:op "peer-connect" :uri uri})]
          (check! (and (= true (get conn "ok")) (= "ahmed" (get-in conn ["peer" "name"])))
                  "peer-b connects natively via loomux://peer?... URI"))

        ;; 5. peer-b /api/state natively merges peer-a's Ora-C tab while hiding private-notes
        (let [st-b (h/http-get-json (:port w-b) "/api/state")
              triage (or (get st-b "triage") [])
              ora-c (first (filter #(and (= (get % "host") "ahmed") (= (get % "tab_name") "Ora-C")) triage))
              priv (first (filter #(and (= (get % "host") "ahmed") (= (get % "tab_name") "private-notes")) triage))]
          (check! (some? ora-c) "peer-b /api/state natively includes peer-a's Ora-C tab badged @ahmed")
          (check! (nil? priv) "Scope enforcement hides peer-a's private-notes tab from peer-b"))

        ;; 6. Universe of REPLs: (on :ahmed '(+ 40 2)) and (mesh-map '(count (*tabs*)))
        (let [ev (h/unix-rpc! (:sock w-b) {:op "eval" :code "(on :ahmed '(+ 40 2))"})
              mm (h/unix-rpc! (:sock w-b) {:op "mesh-map" :code "(count (*tabs*))"})
              ah-val (get-in mm ["results" "ahmed" "value"])]
          (check! (and (= true (get ev "ok")) (h/contains-str? (str (get ev "value")) "42"))
                  "Live REPL (on :ahmed '(+ 40 2)) evaluates remotely on peer-a")
          (check! (and (= true (get mm "ok")) (some? ah-val))
                  "mesh-map fans out Enchant expression across local + @ahmed REPLs"))

        ;; 7. Revoking grant on peer-a immediately blocks peer-b
        (h/unix-rpc! (:sock w-a) {:op "grant-revoke" :grantee "othman"})
        (let [after-rev (h/unix-rpc! (:sock w-b) {:op "mesh-eval" :peer "ahmed" :code "(+ 1 1)"})]
          (check! (= false (get after-rev "ok")) "Revoked grant immediately rejects remote peer REPL eval"))

        ;; 8. Mobile HTML includes intuitive Peers & Sharing UI
        (let [html (h/http-req-raw "127.0.0.1" (:port w-b) "GET" "/" "")]
          (check! (and (h/contains-str? html "peersBackdrop")
                       (h/contains-str? html "grantTeammate")
                       (h/contains-str? html "acceptInvite")
                       (h/contains-str? html "evalOnPeer"))
                  "Mobile UI includes Peers & Sharing sheet (Grant, Accept Invite, Remote REPL)")))

      (if @ok?
        (println (str "[PASS] Cross-user peer grants, scope isolation, Universe of REPLs & mobile UI (" @claims "/" @claims " claims proven)"))
        (println (str "[FAIL] Cross-user peer grants scenario failed")))
      @ok?
      (finally
        (try (h/teardown-env! w-a) (catch _ nil))
        (try (h/teardown-env! w-b) (catch _ nil))))))


;; ── Scenario 11: Modal Buffer Switcher (Full List, Filter, Switch & Close) ──

(defn run-modal-buffer-switcher-scenario! []
  (let [world (h/mux-world {})
        story
        (s/scenario "Modal buffer switcher: full list, +N overflow, filter, switch & close" {:daemon {} :tui {}}
          [(s/does :daemon [:new-tab {:name "buf-alpha-1" :cmd "/bin/sh" :args []}])
           (s/does :daemon [:new-tab {:name "buf-beta-2" :cmd "/bin/sh" :args []}])
           (s/does :daemon [:new-tab {:name "buf-gamma-3" :cmd "/bin/sh" :args []}])
           (s/does :daemon [:new-tab {:name "buf-delta-4" :cmd "/bin/sh" :args []}])
           (s/does :daemon [:new-tab {:name "buf-epsilon-5" :cmd "/bin/sh" :args []}])
           (s/does :daemon [:new-tab {:name "buf-zeta-6" :cmd "/bin/sh" :args []}])
           (s/does :daemon [:new-tab {:name "buf-omega" :cmd "/bin/sh" :args []}])
           (s/does :daemon [:new-tab {:name "buf-closeme" :cmd "/bin/sh" :args []}])
           (s/wait-ms 250)
           (s/does :tui [:attach-tui 30 100])
           (s/sees :tui
             (fn [p _]
               (let [bar (first (String/split (str (:plain p)) "\n"))]
                 (and (h/contains-str? bar "Alt+b Buffers")
                      (not (h/contains-str? bar "buf-alpha-1")))))
             "Top bar points to Alt+b Buffers instead of listing tabs")
           (s/does :tui [:tui-send "\u001bb" 220])
           (s/sees :tui
             (fn [p _]
               (and (h/contains-str? (:plain p) "BUFFERS (9)")
                    (h/contains-str? (:plain p) "buf-alpha-1")
                    (h/contains-str? (:plain p) "buf-omega")
                    (h/contains-str? (:plain p) "buf-closeme")))
             "Alt+b opens modal buffer switcher displaying the full list of all 9 buffers")
           (s/does :tui [:tui-send "omega" 180])
           (s/sees :tui
             (fn [p _]
               (and (h/contains-str? (:plain p) "BUFFERS (1/9)")
                    (h/contains-str? (:plain p) "buf-omega")))
             "Typing filters buffer list live to 1/9 matching buf-omega")
           (s/does :tui [:tui-send "\r" 200])
           (s/does :daemon [:eval "(:tab-name (:item (work-staged-entry @*state*)))"])
           (s/sees :daemon
             (fn [_ ctx] (= "buf-omega" (get (:last ctx) "value")))
             "Pressing Enter stages buf-omega in Triage and closes modal")
           (s/does :tui [:tui-send "\u0007b" 200])
           (s/does :tui [:tui-send "closeme" 180])
           (s/does :tui [:tui-send "\u0018" 220])
           (s/does :tui [:tui-send "\u001b" 180])
           (s/does :daemon [:eval "(count (:tabs @*state*))"])
           (s/sees :daemon
             (fn [_ ctx] (= "8" (get (:last ctx) "value")))
             "Ctrl+g b opens switcher, Ctrl+x closes selected buffer, Esc dismisses modal")])]
    (s/report-result! (s/run-world story world))))


;; ── Scenario 12: Two-Column Live Workbench (Live Stage, Focus, Zoom & Dwell) ─

(defn run-two-col-live-workbench-scenario! []
  (let [world (h/mux-world {})
        story
        (s/scenario "Two-column Work tab: live interactive PTY stage, focus & rail zoom" {:daemon {} :tui {}}
          [(s/does :daemon [:new-tab {:name "alpha-sh" :cmd "/bin/sh" :args ["-c" "printf '\033[32mGREEN_ALPHA_LIVE\033[0m\n'; exec /bin/sh"]}])
           (s/does :daemon [:new-tab {:name "beta-sh" :cmd "/bin/sh" :args ["-c" "printf '\033[33mYELLOW_BETA_LIVE\033[0m\n'; exec /bin/sh"]}])
           (s/does :daemon [:focus-tab "t1"])
           (s/wait-ms 250)
           (s/does :tui [:attach-tui 30 110])
           (s/wait-ms 250)
           (s/sees :tui
             (fn [p _]
               (and (h/contains-str? (:plain p) "alpha-sh")
                    (h/contains-str? (:plain p) "beta-sh")
                    ;; The newest session is the one under the cursor.
                    (h/contains-str? (:plain p) "YELLOW_BETA_LIVE")
                    (h/contains-str? (:plain p) "Enter open")))
             "Work tab renders both sessions in rail and live PTY output in right stage")
           ;; Enter focuses live stage; typing goes straight into alpha-sh PTY without leaving Work tab
           (s/does :tui [:tui-send "\r" 200])
           (s/sees :tui
             (fn [p _] (h/contains-str? (:plain p) "IN SESSION"))
             "Pressing Enter enters the session on the Work tab")
           (s/does :tui [:tui-send "echo STAGE_INTERACT_OK\r" 300])
           (s/sees :tui
             (fn [p _] (h/contains-str? (:plain p) "STAGE_INTERACT_OK"))
             "Keystrokes in LIVE STAGE execute directly inside the staged PTY")
           ;; Alt+Left returns focus to rail; j switches to beta-sh with dwell resize
           (s/does :tui [:tui-send "\u001b[1;3D" 200])
           (s/sees :tui
             (fn [p _] (h/contains-str? (:plain p) "Enter open"))
             "Alt+Left returns keyboard focus from live stage back to rail")
           ;; Esc leaves a session; Shift+Esc (kitty report) reaches the PTY as Esc
           (s/does :tui [:tui-send "\r" 200])
           (s/does :daemon [:eval "(get-in @*state* [:work :focus])"])
           (s/sees :daemon (fn [_ ctx] (= ":stage" (get (:last ctx) "value"))) "Enter re-enters the session")
           (s/does :tui [:tui-send "\u001b[27;2u" 200])
           (s/does :daemon [:eval "(get-in @*state* [:work :focus])"])
           (s/sees :daemon (fn [_ ctx] (= ":stage" (get (:last ctx) "value"))) "Shift+Esc stays in the session (sent to the PTY)")
           (s/does :tui [:tui-send "\u001b" 200])
           (s/does :daemon [:eval "(get-in @*state* [:work :focus])"])
           (s/sees :daemon (fn [_ ctx] (= ":rail" (get (:last ctx) "value"))) "Esc leaves the session back to the list")
           (s/does :tui [:tui-send "j" 350])
           (s/sees :tui
             ;; Newest first: beta-sh is the top row, so j goes down to alpha-sh.
             (fn [p _] (and (h/contains-str? (:plain p) "GREEN_ALPHA_LIVE")
                            (not (h/contains-str? (:plain p) "YELLOW_BETA_LIVE"))))
             "Pressing j switches staged live PTY to alpha-sh and auto-fits viewport")
           ;; Alt+z collapses rail to full-width zoomed live stage, expanding PTY cols
           (s/does :daemon [:eval "(:cols (:rect (:pane (work-staged-entry @*state*))))"])
           (s/sees :daemon
             (fn [_ ctx] (and (not= "110" (get (:last ctx) "value"))
                              (> (count (str (get (:last ctx) "value"))) 0)))
             "Staged PTY in two-column mode is narrower than full 110-col terminal")
           (s/does :tui [:tui-send "\u001bz" 250])
           (s/does :daemon [:eval "(:cols (:rect (:pane (work-staged-entry @*state*))))"])
           (s/sees :daemon
             (fn [_ ctx] (= "110" (get (:last ctx) "value")))
             "Alt+z collapses rail and expands staged PTY to full 110-col terminal width")
           (s/does :tui [:tui-send "\u001bz" 200])
           (s/sees :tui
             (fn [p _] (and (h/contains-str? (:plain p) "alpha-sh")
                            (h/contains-str? (:plain p) "beta-sh")))
             "Pressing Alt+z again restores the two-column rail + live stage")])]
    (s/report-result! (s/run-world story world))))


;; ── Scenario 13: Phase 2 Grouped 2-Line Rail, Contextual Header & Resizable Divider ─

(defn run-two-col-rail-and-divider-scenario! []
  (let [world (h/mux-world {})
        story
        (s/scenario "Two-column Work tab Phase 2: grouped rail, parked fold, contextual header & resizable divider" {:daemon {} :tui {}}
          [(s/does :daemon [:new-tab {:name "📄🚀 idle-shell" :cmd "/bin/sh" :args []}])
           (s/does :daemon [:new-tab {:name "blocked-agent" :cmd "/bin/sh" :args []}])
           (s/does :daemon [:focus-tab "t1"])
           (s/wait-ms 250)
           (s/does :daemon [:send-keys "blocked-agent" "printf '\\033]9;Approve git push?\\007'" true])
           (s/wait-ms 250)
           (s/does :tui [:attach-tui 30 110])
           (s/wait-ms 250)
           (s/sees :tui
             (fn [p _] (and (h/contains-str? (:plain p) "[o by project]")
                            (h/contains-str? (:plain p) "s by status")))
             "Top bar shows the grouping shortcuts, by project first")
           (s/does :daemon [:eval "(and (= (fit-work-text \"📄 runs\" 8) \"📄 runs \") (= (fit-work-text \"ab🚀cd\" 4) \"ab… \") (= (fit-work-text \"👩‍💻x\" 3) \"👩‍💻x\"))"])
           (s/sees :daemon (fn [_ ctx] (= "true" (get (:last ctx) "value"))) "Emoji titles pad and clip in whole terminal cells")
           (s/does :tui [:tui-send "s" 250])
           (s/sees :tui
             (fn [p _]
               (let [txt (:plain p)
                     i-needs (index-of txt "NEEDS YOU (1)")
                     i-done  (index-of txt "IDLE (1)")]
                 (and (some? i-needs) (some? i-done) (< i-needs i-done)
                      (h/contains-str? txt "NEEDS YOU: [y] Approve")
                      (h/contains-str? txt "blocked-agent"))))
             "s groups the rail NEEDS YOU above IDLE and shows contextual blocked approval header")
           (s/sees :tui
             (fn [p _]
               ;; Plain VT drops the second cell of each wide glyph.
               (let [lines (split (:plain p) "\n")
                     row (fn [name] (first (filter #(h/contains-str? % name) lines)))]
                 (and (= 36 (index-of (str (row "⚡blocked-agent")) "│"))
                      (= 35 (index-of (str (row "📄🚀 idle-shell")) "│")))))
             "The blocked marker and two emoji in a title both leave the divider at column 38")
           ;; Park the selected blocked session -> folds into collapsed PARKED (1) [P]
           (s/does :tui [:tui-send "p" 250])
           (s/sees :tui
             (fn [p _] (h/contains-str? (:plain p) "PARKED (1)  [P]"))
             "Pressing p folds parked session into collapsible PARKED (1) toggle")
           ;; Press P to expand parked group
           (s/does :tui [:tui-send "P" 250])
           (s/sees :tui
             (fn [p _] (and (h/contains-str? (:plain p) "PARKED (1)")
                            (h/contains-str? (:plain p) "blocked-agent")))
             "Pressing P expands the PARKED group in the rail")
           (s/does :tui [:tui-send "p" 250])
           (s/does :daemon [:eval "(count (filter #(= (wm/session-status %) :parked) (triage-items @*state*)))"])
           (s/sees :daemon (fn [_ ctx] (= "0" (get (:last ctx) "value"))) "p on a parked session unparks it")
           ;; Press > twice to widen rail by +6 cols, shrinking staged PTY width by 6 cols
           (s/does :daemon [:eval "(:left-w (work-layout-metrics @*state*))"])
           (s/sees :daemon (fn [_ ctx] (= "37" (get (:last ctx) "value"))) "Default rail width at 110 cols is 37")
           (s/does :tui [:tui-send ">>" 250])
           (s/does :daemon [:eval "(:left-w (work-layout-metrics @*state*))"])
           (s/sees :daemon (fn [_ ctx] (= "43" (get (:last ctx) "value"))) "Pressing >> widens rail by +6 cols to 43")
           (s/does :tui [:tui-send "<" 200])
           (s/does :daemon [:eval "(:left-w (work-layout-metrics @*state*))"])
           (s/sees :daemon (fn [_ ctx] (= "40" (get (:last ctx) "value"))) "Pressing < narrows rail by -3 cols to 40")
           (s/does :tui [:tui-send "=" 200])
           (s/does :daemon [:eval "(:left-w (work-layout-metrics @*state*))"])
           (s/sees :daemon (fn [_ ctx] (= "37" (get (:last ctx) "value"))) "Pressing = resets rail width to auto (37)")])]
    (s/report-result! (s/run-world story world))))


;; ── Scenario 14: Phase 3 Cohesive Inbox, Projects & Sessions Right Pane ──────

(defn run-two-col-inbox-projects-scenario! []
  (let [world (h/mux-world {})
        tmp-proj (str "/tmp/loom-p3-proj-" (ec.lang.time/system-time :millisecond))
        _ (ec.io.fs/mkdir-p tmp-proj)
        _ (ec.io.fs/write (str tmp-proj "/README.bl.org") "* Phase 3 Project\nPEEK_DOC_BODY_OK\n")
        long-body (str "# Weekly Brief\n\n"
                       "This is a deliberately long paragraph with many words to verify that word wrapping flows cleanly without clipping the TAIL_MARKER_WRAP_99 at the end of the sentence.\n\n"
                       (join "\n" (map #(str "- Item line " %) (range 1 28)))
                       "\nBOTTOM_SCROLL_ANCHOR_77")
        inject-code (str "(do "
                         "(reset! *state* (-> @*state* "
                         "(assoc-in [:work :messages] [{\"id\" \"m1\" \"sender\" \"alice\" \"topic\" \"ops\" \"title\" \"Long Status Brief\" \"body\" " (ec.data.codec.json/encode long-body) "}]) "
                         "(assoc-in [:work :messages-loaded?] true) "
                         "(assoc-in [:work :projects] [{:name \"demo-p3\" :path " (ec.data.codec.json/encode tmp-proj) " :branch \"main\" :dirty 2 :touched-ms (now-ms)}]) "
                         "(assoc-in [:work :projects-loaded?] true))) "
                         "(compose-and-send-frame! true) :ok)")
        story
        (s/scenario "Two-column Work tab Phase 3: wrapped scrollable Inbox, Projects docs & Peek" {:daemon {} :tui {}}
          [(s/does :daemon [:focus-tab "t1"])
           (s/does :tui [:attach-tui 24 100])
           (s/does :daemon [:eval inject-code])
           (s/wait-ms 150)
           ;; Switch to 2 Inbox
           (s/does :tui [:tui-send "2" 250])
           (s/sees :tui
             (fn [p _]
               (and (h/contains-str? (:plain p) "2 Inbox 1")
                    (h/contains-str? (:plain p) "Long Status Brief")
                    (h/contains-str? (:plain p) "TAIL_MARKER_WRAP_99")))
             "Inbox shows your-move count and word-wraps long paragraph without clipping TAIL_MARKER_WRAP_99")
           ;; Scroll down with PgDn to reveal bottom anchor
           (s/does :tui [:tui-send "\u001b[6~" 120])
           (s/does :tui [:tui-send "\u001b[6~" 120])
           (s/does :tui [:tui-send "\u001b[6~" 150])
           (s/sees :tui
             (fn [p _] (h/contains-str? (:plain p) "BOTTOM_SCROLL_ANCHOR_77"))
             "PgDn scrolls Inbox right pane to reveal BOTTOM_SCROLL_ANCHOR_77")
           ;; Switch to 3 Projects
           (s/does :tui [:tui-send "3" 250])
           (s/sees :tui
             (fn [p _]
               (and (h/contains-str? (:plain p) "demo-p3  (main *2)")
                    (h/contains-str? (:plain p) "PROJECT DOCS (1)")
                    (h/contains-str? (:plain p) "README.bl.org")))
             "Projects right pane renders branch/dirty badge, ACTIVE SESSIONS & PROJECT DOCS")
           ;; Press e to open README.bl.org in Peek overlay
           (s/does :tui [:tui-send "e" 250])
           (s/sees :tui
             (fn [p _]
               (and (h/contains-str? (:plain p) "PEEK:")
                    (h/contains-str? (:plain p) "PEEK_DOC_BODY_OK")))
             "Pressing e on a project opens its README.bl.org directly in Peek overlay")])]
    (try
      (s/report-result! (s/run-world story world))
      (finally
        (try (ec.sys/cmd "rm" ["-rf" tmp-proj]) (catch _ nil))))))

;; ── Scenario 11: Natural-Language Inbox -> Fast Harness Pre-Filled Approval Notification ──

(defn run-inbox-action-approval-scenario! []
  (let [w-a (h/setup-env! {})
        w-b (h/setup-env! {})
        ok? (atom true)
        claims (atom 0)
        check! (fn [cond? msg]
                 (swap! claims + 1)
                 (when (not cond?)
                   (reset! ok? false)
                   (println (str "  [FAIL] " msg))))]
    (try
      ;; 1. Ahmed has an Ora-C tab open
      (h/unix-rpc! (:sock w-a) {:op "new-tab" :name "Ora-C" :project "Ora-C" :cmd "/bin/sh" :args []})
      (ec.runtime.process/sleep 150)

      ;; 2. Natural-language Station Inbox message from @othman arrives at Ahmed's daemon
      (let [ing (h/unix-rpc! (:sock w-a)
                             {:op "ingest-inbox-message"
                              :message {:id "msg-orac-01"
                                        :sender "amine"
                                        :topic "ora-c"
                                        :title "Ora-C tasks sync"
                                        :body "Hey Ahmed, can you share your Ora-C session and REPL with me so I can extract the tasks into Team Machine?"}})
            st-a (h/http-get-json (:port w-a) "/api/state")
            stat-a (h/http-get-json (:port w-a) "/api/status")
            notifs (or (get st-a "notifications") [])
            n0 (first notifs)]
        (check! (and (= true (get ing "ok")) (= 1 (count notifs)))
                "Fast harness converts natural-language Inbox message into 1 pre-filled notification card")
        (check! (and (= "grant-request" (get n0 "kind"))
                     (= "amine" (get n0 "grantee"))
                     (= "full" (get n0 "preset"))
                     (= "Ora-C" (get n0 "scope")))
                "Pre-filled notification accurately extracts grantee=amine, preset=full, scope=Ora-C")
        (check! (= 1 (count (or (get stat-a "notifications") [])))
                "/api/status exposes pre-filled notifications to Android LoomuxNotifyService")

        ;; 3. Ahmed approves in 1 tap via HTTP /api/action (same call Mobile & TUI make)
        (let [app (h/http-post-json (:port w-a) "/api/action" {:op "approve-notification" :id (get n0 "id")})
              tok (get-in app ["grant" "token"])
              uri (str "loomux://peer?name=ahmed&host=127.0.0.1&port=" (:port w-a) "&token=" tok "&caps=read,write,attach,eval&scope=Ora-C")
              st-a2 (h/http-get-json (:port w-a) "/api/state")]
          (check! (and (= true (get app "ok")) (string? tok) (> (count tok) 10))
                  "1-tap approve-notification mints scoped grant on Ahmed's daemon")
          (check! (= 0 (count (or (get st-a2 "notifications") [])))
                  "Approved notification is cleared from Notifications Manager")

          ;; 4. Invite arrives in Othman's inbox -> fast harness creates 1-tap peer-invite card -> Othman approves -> REPL works!
          (let [ing-b (h/unix-rpc! (:sock w-b)
                                   {:op "ingest-inbox-message"
                                    :message {:id "msg-inv-01"
                                              :sender "ahmed"
                                              :topic "loom/grant"
                                              :title "Loomux share from @ahmed (scope: Ora-C)"
                                              :body (str "Accept here: " uri)}})
                inv-card (first (or (get ing-b "notifications") []))
                acc-b (h/http-post-json (:port w-b) "/api/action" {:op "approve-notification" :id (get inv-card "id")})
                ev-b (h/unix-rpc! (:sock w-b) {:op "eval" :code "(on :ahmed '(+ 40 2))"})]
            (check! (and (= "peer-invite" (get inv-card "kind")) (= "ahmed" (get inv-card "peer_name")))
                    "Recipient's fast harness surfaces 1-tap peer-invite notification card")
            (check! (and (= true (get acc-b "ok")) (= true (get ev-b "ok")) (h/contains-str? (str (get ev-b "value")) "42"))
                    "1-tap Accept & Connect enables immediate remote REPL eval (on :ahmed '(+ 40 2)) => 42"))))

      ;; 5. Mobile HTML renders Actionable Notifications UI
      (let [html (h/http-req-raw "127.0.0.1" (:port w-a) "GET" "/" "")]
        (check! (and (h/contains-str? html "approveNotif")
                     (h/contains-str? html "dismissNotif")
                     (h/contains-str? html "setNotifPreset")
                     (h/contains-str? html "Actionable Notifications"))
                "Mobile Now tab includes 1-tap Actionable Notifications Manager UI"))

      (if @ok?
        (println (str "[PASS] Natural-language Inbox -> Fast Harness Pre-Filled Approval Notification (" @claims "/" @claims " claims proven)"))
        (println (str "[FAIL] Inbox action approval scenario failed")))
      @ok?
      (finally
        (try (h/teardown-env! w-a) (catch _ nil))
        (try (h/teardown-env! w-b) (catch _ nil))))))


;; ── Scenario 16: Cursor-Only Redraw (Space) & Alt-Screen Mouse Wheel Scroll ──

(defn run-scroll-and-space-scenario! []
  (let [world (h/mux-world {})
        fake-dir (str "/tmp/loom-fake-agy-" (ec.lang.time/system-time :millisecond))
        fake-agy (str fake-dir "/agy")
        _ (ec.io.fs/mkdir-p fake-dir)
        _ (ec.sys/cmd "ln" ["-sf" "/bin/sh" fake-agy])
        story
        (s/scenario "Cursor-only redraw on Space & alt-screen mouse wheel forwarding" {:daemon {} :tui {}}
          [;; 1. Shell tab: typing a Space must immediately advance the rendered TUI cursor col!
           (s/does :daemon [:new-tab {:name "space-sh" :cmd "/bin/sh" :args []}])
           (s/does :daemon [:focus-tab "t2"])
           (s/does :tui [:attach-tui 24 90])
           (s/does :tui [:tui-send "abc" 200])
           (s/does :daemon [:eval "(second @*last-cursor*)"])
           (s/witness :daemon (fn [_ ctx] (get (:last ctx) "value")) :col-before-space)
           (s/does :tui [:tui-send " " 200])
           (s/does :daemon [:eval "(second @*last-cursor*)"])
           (s/sees :daemon
             (fn [_ ctx]
               (let [c1 (int (or (try (ec.data.codec/digits-to-integer (ec.data.bytes/to-list (str (get-in ctx [:witnesses :col-before-space])))) (catch _ 0)) 0))
                     c2 (int (or (try (ec.data.codec/digits-to-integer (ec.data.bytes/to-list (str (get (:last ctx) "value")))) (catch _ 0)) 0))]
                 (= c2 (+ c1 1))))
             "Typing Space advances rendered TUI cursor column even when cell content is unchanged")
           ;; 2. Alt-screen agent pane: wheel up must forward SGR wheel sequence to PTY even if mouse-tracking was lost!
           ;; The fake agent runs as a process named agy, so /proc detection keeps
           ;; it an agent instead of demoting it to a shell on its next scan.
           (s/does :daemon [:new-tab {:name "alt-agent" :harness "agy" :cmd fake-agy :args ["-c" "printf '\\033[?1049hALT_READY\\n'; stty raw -echo; dd bs=1 count=11 2>/dev/null | od -An -tx1 | tr -d '\\n' > /tmp/loom-wheel-cap.txt; sleep 5"]}])
           (s/does :daemon [:focus-tab "t3"])
           (s/wait-ms 250)
           (s/does :tui [:tui-send "\u001b[<64;20;10M" 250])
           (s/sees :daemon
             (fn [_ _]
               (let [cap (try (str (ec.io.fs/read "/tmp/loom-wheel-cap.txt")) (catch _ ""))]
                 (h/contains-str? cap "1b 5b 3c 36 34")))
             "Mouse wheel on alt-screen agent pane forwards SGR wheel sequence to PTY")])]
    (try
      (s/report-result! (s/run-world story world))
      (finally
        (try (ec.sys/cmd "rm" ["-rf" "/tmp/loom-wheel-cap.txt" fake-dir]) (catch _ nil))))))

;; ── Suite Runner ─────────────────────────────────────────────────────────────

;; ── Scenario 17: Threaded Inbox → project → linked session, Projects by frecency ─

(defn run-inbox-threads-and-frecency-scenario! []
  (let [world (h/mux-world {:env {"LOOM_MUX_INBOX_MOCK" "1"}})
        root (str "/tmp/loom-threads-" (ec.lang.time/system-time :millisecond))
        p-alpha (str root "/alpha-app")
        p-beta (str root "/beta-svc")
        _ (ec.io.fs/mkdir-p p-alpha)
        _ (ec.io.fs/mkdir-p p-beta)
        now (ec.lang.time/system-time :millisecond)
        ago (fn [h] (str (- now (* h 3600000))))
        me (or (ec.sys/env "USER") "local")
        msgs [{"id" "m1" "thread" "t1" "sender" me "topic" "beta-svc/deploy" "title" "Deploy beta" "created" (ago 3) "body" "Ready to ship THREAD_FIRST_BODY"}
              {"id" "m2" "thread" "t1" "sender" "amine" "topic" "beta-svc/deploy" "title" "Re: Deploy beta" "created" (ago 1) "body" "Can you ship THREAD_SECOND_BODY?"}
              {"id" "m3" "thread" "m3" "sender" "ahmed" "topic" "general" "title" "Lunch plans" "created" (ago 2) "body" "hi"}]
        inject (str "(do (reset! *state* (-> @*state* "
                    "(assoc-in [:work :messages] " (pr-str msgs) ") "
                    "(assoc-in [:work :messages-loaded?] true) "
                    "(assoc-in [:work :projects] [{:name \"alpha-app\" :path " (pr-str p-alpha) "} {:name \"beta-svc\" :path " (pr-str p-beta) "}]) "
                    "(assoc-in [:work :projects-loaded?] true))) "
                    "(compose-and-send-frame! true) :ok)")
        story
        (s/scenario "Threaded Inbox: reply, assign, start linked session; Projects by frecency" {:daemon {} :tui {}}
          [(s/does :daemon [:focus-tab "t1"])
           (s/does :tui [:attach-tui 30 120])
           (s/does :daemon [:eval inject])
           (s/wait-ms 150)
           (s/does :tui [:tui-send "2" 250])
           (s/sees :tui
             (fn [p _] (let [txt (:plain p)]
                         (and (h/contains-str? txt "YOUR MOVE · 2")
                              (h/contains-str? txt "AM Deploy beta")
                              (h/contains-str? txt "2 messages")
                              (not (h/contains-str? txt "Sessions"))
                              (h/contains-str? txt "THREAD_FIRST_BODY")
                              (h/contains-str? txt "THREAD_SECOND_BODY"))))
             "Two messages show as one thread with both bodies, waiting on you, asks first")
           (s/does :tui [:tui-send "j" 150])
           (s/does :daemon [:eval (str "(do (swap! *thread-assign* assoc \"m3\" {\"ask\" \"Lunch on Friday?\" \"action\" \"reply\" "
                                        "\"reply\" \"FRIDAY_WORKS\" \"by\" \"copilot\"}) (compose-and-send-frame! true) :ok)")])
           (s/wait-ms 150)
           (s/sees :tui (fn [p _] (let [txt (:plain p)]
                                    (and (h/contains-str? txt "✦ reply · Lunch on Friday?")
                                         (h/contains-str? txt "✦ PROPOSED  REPLY")
                                         (h/contains-str? txt "FRIDAY_WORKS"))))
             "The copilot's proposal shows on the row and as a card")
           (s/does :tui [:tui-send "d" 200])
           (s/sees :tui (fn [p _] (h/contains-str? (:plain p) "> FRIDAY_WORKS"))
             "d does the proposal: opens the reply with the proposed draft")
           (s/does :tui [:tui-send "\u001b" 150])
           (s/does :tui [:tui-send "S" 150])
           (s/does :tui [:tui-send "t" 250])
           (s/sees :tui (fn [p _] (h/contains-str? (:plain p) "▸ 1 snoozed"))
             "S t snoozes the thread into the fold")
           (s/does :tui [:tui-send "z" 200])
           (s/sees :tui (fn [p _] (h/contains-str? (:plain p) "SNOOZED · 1"))
             "z opens the fold")
           (s/does :tui [:tui-send "z" 150])
           (s/does :tui [:tui-send "k" 150])
           (s/does :tui [:tui-send "r" 150])
           (s/does :tui [:tui-send "on it\r" 250])
           (s/does :daemon [:eval "(count (filter #(= (get % \"thread\") \"t1\") (get-in @*state* [:work :messages])))"])
           (s/sees :daemon (fn [_ ctx] (= "3" (get (:last ctx) "value"))) "r replies inside the thread")
           ;; Copilot is offline in tests: assignment falls back to the topic
           (s/does :tui [:tui-send "a" 600])
           (s/does :daemon [:eval "(get-in @*thread-assign* [\"t1\" \"project\"])"])
           (s/sees :daemon (fn [_ ctx] (h/contains-str? (get (:last ctx) "value") "beta-svc"))
             "a assigns the thread to a project (topic fallback when the copilot is offline)")
           ;; A: pick a project and a harness (Shift+Tab -> shell), Enter starts a linked session
           (s/does :tui [:tui-send "A" 200])
           (s/does :tui [:tui-send "alpha" 150])
           (s/does :tui [:tui-send "\u001b[Z" 150])
           (s/does :tui [:tui-send "\r" 600])
           (s/sees :tui (fn [p _] (h/contains-str? (:plain p) "IN SESSION"))
             "Enter starts the session and opens it")
           (s/does :daemon [:eval "(let [t (last (:tabs @*state*))] [(:station-thread t) (:cwd (first (:panes t)))])"])
           (s/sees :daemon (fn [_ ctx] (let [v (str (get (:last ctx) "value"))]
                                         (and (h/contains-str? v "t1") (h/contains-str? v "alpha-app"))))
             "The session is linked to the thread and runs in the picked project")
           (s/does :tui [:tui-send "\u001b" 200])
           (s/does :tui [:tui-send "2" 250])
           (s/sees :tui (fn [p _] (let [txt (:plain p)]
                                    (and (h/contains-str? txt "RUNNING · 1")
                                         (h/contains-str? txt "AM Deploy beta")
                                         (h/contains-str? txt "→ alpha-app"))))
             "The thread moves to RUNNING with its session and project")
           (s/does :tui [:tui-send "t" 200])
           (s/sees :tui (fn [p _] (let [txt (:plain p)]
                                    (and (h/contains-str? txt "1/1")
                                         (not (h/contains-str? txt "RUNNING · 1")))))
             "t is triage: one thread fills the screen")
           (s/does :tui [:tui-send "\u001b" 150])
           ;; Projects: the visited project ranks first
           (s/does :tui [:tui-send "3" 250])
           (s/does :daemon [:eval "(:name (first (get-in @*state* [:work :projects])))"])
           (s/sees :daemon (fn [_ ctx] (h/contains-str? (get (:last ctx) "value") "alpha-app"))
             "Projects are ordered by frecency")])]
    (s/report-result! (s/run-world story world))))

;; ── Scenario: Rail motion (rename decode, sliding rows, state pulse) ─────────

(defn run-rail-motion-scenario! []
  (let [world (h/mux-world {})
        value-has (fn [sub] (fn [_ ctx] (h/contains-str? (str (get (:last ctx) "value")) sub)))
        block-beta (str "(let [s @*state*] (reset! *state* (assoc s :tabs (mapv (fn [t] (if (= (:name t) \"beta-sh\") "
                        "(assoc t :panes (mapv #(assoc % :state \"blocked\") (:panes t))) t)) (:tabs s)))) "
                        "(request-work-paint! true) :ok)")
        beta-key "(:id (first (:panes (first (filter #(= (:name %) \"beta-sh\") (:tabs @*state*))))))"
        story
        (s/scenario "Rail motion: renames decode in, moved rows slide, state changes pulse" {:daemon {} :tui {}}
          [(s/does :daemon [:new-tab {:name "alpha-sh" :project "alpha" :cmd "/bin/sh" :args []}])
           (s/does :daemon [:new-tab {:name "beta-sh" :project "alpha" :cmd "/bin/sh" :args []}])
           (s/does :daemon [:new-tab {:name "gamma-sh" :project "alpha" :cmd "/bin/sh" :args []}])
           (s/does :tui [:attach-tui 30 110])
           (s/wait-ms 300)
           (s/does :tui [:tui-send "\u001b" 250])
           (s/does :tui [:tui-send "s" 400])
           ;; Rename: the rail scrambles, then the new name locks in
           (s/does :tui [:tui-clear-raw])
           (s/does :daemon [:rpc {:op "auto-rename-tab" :tab "gamma-sh" :name "renamed-gamma"}])
           (s/does :tui [:tui-drain 140])
           ;; The rail row, not the stage header (which names the selected session).
           (s/sees :tui (fn [p _] (and (h/contains-str? (:raw p) "ren")
                                       (not (h/contains-str? (:plain p) "○ renamed-gamma"))))
             "Mid-rename the title is still decoding")
           (s/does :tui [:tui-drain 900])
           (s/sees :tui (fn [p _] (h/contains-str? (:plain p) "renamed-gamma"))
             "The new name settles on the rail")
           (s/does :daemon [:eval "(boolean (some :anim (:tabs @*state*)))"])
           (s/sees :daemon (value-has "false") "The rename animation ends")
           ;; State change after a quiet spell (an idle rail paints nothing):
           ;; the row still pulses and slides to the top group
           (s/wait-ms 5500)
           (s/does :daemon [:eval block-beta])
           (s/does :tui [:tui-drain 120])
           (s/does :daemon [:eval (str "[(some? (:flash (rail-fx :triage " beta-key "))) "
                                       "(boolean (some (fn [[_ v]] (not= (:x v) (double (erlang/round (:x v))))) "
                                       "(:pos (:triage @*rail-motion*))))]")])
           (s/sees :daemon (value-has "[true true]") "The blocked row pulses and is mid-slide")
           (s/does :tui [:tui-drain 900])
           (s/does :daemon [:eval "(boolean (some (fn [[_ v]] (not= 0.0 (:v v))) (:pos (:triage @*rail-motion*))))"])
           (s/sees :daemon (value-has "false") "Rows come to rest")
           (s/sees :tui (fn [p _] (let [ls (vec (String/split (str (:plain p)) "\n"))
                                        at (fn [sub] (first (filter #(h/contains-str? (nth ls %) sub) (range (count ls)))))]
                                    (and (some? (at "⚡ beta-sh")) (some? (at "○ alpha-sh")) (< (at "⚡ beta-sh") (at "○ alpha-sh")))))
             "The blocked session ends above the others")])]
    (s/report-result! (s/run-world story world))))

(defn -main []
  (println "=== Loomux Pure-Enchant Scenario Suite ===")
  (let [only (ec.sys/env "LOOM_TEST_ONLY")
        all-fns [["boot" run-boot-and-topbar-scenario!]
                 ["narrow-sidebar" run-narrow-sidebar-scenario!]
                 ["jump-new" run-jump-and-new-here-scenario!]
                 ["triage-order" run-triage-order-scenario!]
                 ["osc" run-osc-and-grep-scenario!]
                 ["layouts" run-layouts-and-mcp-scenario!]
                 ["shell-agent" run-shell-to-agent-scenario!]
                 ["mobile-vt" run-new-folder-and-mobile-vt-scenario!]
                 ["resize" run-antigravity-window-resize-scenario!]
                 ["cassette" run-agent-running-vs-idle-cassette-scenario!]
                 ["display" run-display-and-mobile-perf-scenario!]
                 ["handoff" run-handoff-cursor-integrity-scenario!]
                 ["peer-grants" run-peer-grants-and-repl-universe-scenario!]
                 ["buffers" run-modal-buffer-switcher-scenario!]
                 ["two-col-live" run-two-col-live-workbench-scenario!]
                 ["two-col-rail" run-two-col-rail-and-divider-scenario!]
                 ["two-col-docs" run-two-col-inbox-projects-scenario!]
                 ["inbox-action-approval" run-inbox-action-approval-scenario!]
                 ["scroll-space" run-scroll-and-space-scenario!]
                 ["inbox-threads" run-inbox-threads-and-frecency-scenario!]
                 ["motion" run-rail-motion-scenario!]]
        chosen (if (and (string? only) (> (count only) 0))
                 (vec (filter #(= (first %) only) all-fns))
                 all-fns)
        _ (when (empty? chosen) (throw "Unknown scenario"))
        results (mapv (fn [[_ f]] (f)) chosen)
        passed (count (filter true? results))
        total (count results)]
    (println (str "=== Summary: " passed "/" total " scenarios passed ==="))
    (when (< passed total)
      (ec.sys/exit 1))))

(-main)
