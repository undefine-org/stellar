;; Shared rail compatibility mode (loom-mux desktop rail).
;; The packaged task window frontend lives in ../task_desktop.py.
;; Loomux desktop: a persistent Wayland session (ecwm) next to the panes.
;;
;; ecwm, Enchant's own compositor, runs on this machine as the user unit
;; `loom-ecwm`. Its display `wayland-loom` belongs to loom-mux: panes started
;; while it runs export it, so a GUI program launched from any pane opens
;; there. The session lives independently of every viewer.
;;
;; A viewer is a Wayland session somewhere else. From Interface:
;;
;;   waypipe ssh work loom-mux desktop
;;
;; waypipe gives the remote command a display that is the laptop's own;
;; `loom-mux desktop` asks ecwm to present itself there (one window holding
;; the whole session, input forwarded with the laptop's keymap) and stays until
;; that window closes or the connection drops. ecwm and its programs carry on
;; headless; the next attach shows them again.
;;
;; ecwm is also the Work rail's desktop: it draws the rail as a sidebar from
;; this daemon's socket (desktop-view / desktop-act), keeps a stage window
;; (`loom-mux attach --stage`) showing the selected session, and opens
;; programs through `loom-mux desktop run`.
;;
;; Pure decisions (argument parsing, unit argv, display paths) are checked by
;; test/desktop_test.ec; the rest talks to systemd and ecwm's control socket.

(ns stellar.core.desktop)

(defn- s [v] (if (nil? v) "" (str v)))
(defn- blank? [v] (= "" (trim (s v))))
(defn- env [k] (let [v (ec.sys/env k)] (when-not (blank? v) v)))

;; LOOMUX_DESKTOP_NAME runs a second, separate desktop (tests use it so they
;; never touch yours): its own unit, display, control socket and slice.
(def instance (when-let [n (env "LOOMUX_DESKTOP_NAME")] (str "-" n)))
(def display-name (str "wayland-loom" instance))
(def unit (str "loom-ecwm" instance))
(def slice (str "loom-desktop" instance ".slice"))

(defn runtime-dir []
  (or (env "XDG_RUNTIME_DIR") (str "/run/user/" (s (or (env "UID") "1000")))))

(defn display-path
  "Absolute socket path for a Wayland display name (names are relative to the
   runtime dir; absolute names are used as they are)."
  [rt name]
  (if (starts-with? (s name) "/") (s name) (str rt "/" name)))

(defn control-path [rt] (str rt "/" unit ".sock"))

(defn pane-env
  "Environment a new pane gets while the desktop runs."
  [rt]
  {"WAYLAND_DISPLAY" display-name "XDG_RUNTIME_DIR" rt})

(defn loom-env
  "What ecwm needs to be the Work rail's desktop. `ctx`: {:socket :session
   :loom-bin :terminal}; nil for a bare desktop."
  [ctx]
  (when (and ctx (not (blank? (:socket ctx))))
    (let [lm (or (:loom-bin ctx) "loom-mux")
          term (or (:terminal ctx) "foot")]
      {"ECWM_LOOM_SOCKET" (:socket ctx)
       "LOOM_MUX_SOCKET" (:socket ctx)
       "ECWM_LOOM_STAGE" (str term " --app-id=loom-stage " lm " attach --session " (or (:session ctx) "loom") " --stage")
       "ECWM_LAUNCH" (str lm (if (= "0" (env "LOOMUX_TASK_WINDOWS")) " desktop rail run" " desktop run"))
       "ECWM_TERMINAL" term})))

(defn unit-argv
  "systemd-run argv starting ecwm as a transient user service. RFB and the
   Delta-WS viewer listen on every interface without authentication, so they
   stay off: the desktop is reached only through a host display. `extra` is
   more environment (the rail, fonts, PATH)."
  ([ecwm-bin rt] (unit-argv ecwm-bin rt {}))
  ([ecwm-bin rt extra]
   (vec (concat ["systemd-run" "--user" (str "--unit=" unit) "--collect"
                 "--property=Restart=on-failure" "--property=MemoryMax=2G"
                 (str "--setenv=XDG_RUNTIME_DIR=" rt)
                 (str "--setenv=WAYLAND_DISPLAY=" display-name)
                 (str "--setenv=ECWM_SOCKET=" (control-path rt))
                 "--setenv=ECWM_VNC_PORT=off" "--setenv=ECWM_WS_PORT=off"]
                (map (fn [k] (str "--setenv=" k "=" (get extra k))) (sort (keys (or extra {}))))
                [ecwm-bin]))))

(defn ecwm-bin [] (or (env "LOOMUX_ECWM") "ecwm"))
(defn terminal-argv [] [(or (env "LOOMUX_DESKTOP_TERMINAL") "foot")])

(def passed-env
  "Caller variables the desktop keeps: fonts for the sidebar, PATH for programs."
  ["PATH" "ENCHANT_FONT_SANS" "ENCHANT_FONT_SANS_BOLD" "ENCHANT_FONT_MONO" "ENCHANT_FONT_MONO_BOLD"])

(defn unit-env [ctx]
  (merge (into {} (keep (fn [k] (when-let [v (env k)] [k v])) passed-env))
         (loom-env (when ctx (merge {:loom-bin (env "LOOM_MUX_BIN") :terminal (first (terminal-argv))} ctx)))))

(defn host-display
  "The display to present on: --display NAME, else WAYLAND_DISPLAY unless it
   is our own (attaching ecwm to itself would deadlock it)."
  [args wayland-display]
  (let [explicit (second (drop-while (fn [a] (not= a "--display")) args))
        d (or explicit wayland-display)]
    (when (and (not (blank? d)) (not= d display-name)) d)))

(defn parse-reply
  "ecwm answers `(host)` with an EDN map; nil when it is not readable."
  [txt]
  (let [v (try (read-string (s txt)) (catch _ nil))]
    (when (map? v) v)))

;; ── ecwm control socket ─────────────────────────────────────────────────────

(defn- sleep-ms [ms] (ec.runtime.process/sleep ms))

(defn control!
  "Send one request to ecwm, return its reply line (nil when it is not running)."
  [rt req]
  (let [fd (try (ec.unix/try-connect (control-path rt)) (catch _ nil))]
    (when (some? fd)
      (try
        (ec.unix/write fd req)
        (loop [buf "" tries 0]
          (let [chunk (try (ec.unix/read fd 65536) (catch _ :eof))]
            (cond
              (or (= chunk :eof) (>= tries 200)) (trim buf)
              (some? chunk) (recur (str buf chunk) (inc tries))
              :else (do (sleep-ms 10) (recur buf (inc tries))))))
        (finally (try (ec.unix/close fd) (catch _ nil)))))))

(defn status [rt]
  (parse-reply (control! rt "(host)")))

(defn running? [rt] (some? (status rt)))

(defn live-pane-env
  "pane-env while the desktop's sockets exist, else {}. Only looks at files:
   it runs on the daemon's loop for every new pane."
  []
  (let [rt (runtime-dir)]
    (if (and (ec.io.fs/exists? (control-path rt)) (ec.io.fs/exists? (display-path rt display-name)))
      (pane-env rt)
      {})))


(defn- run! [argv]
  (let [r (try (ec.sys/cmd (first argv) (vec (rest argv))) (catch e [(str e) 1]))]
    {:ok (= 0 (nth r 1 1)) :output (trim (s (first r)))}))

(defn ensure!
  "Start the desktop unless it is running. Returns {:ok :started? :error}.
   `ctx` names the loom-mux daemon whose rail it shows."
  [rt ctx]
  (if (running? rt)
    {:ok true :started? false}
    (do
      ;; A failed earlier run leaves the unit name taken until it is reset.
      (run! ["systemctl" "--user" "reset-failed" (str unit ".service")])
      (let [r (run! (unit-argv (ecwm-bin) rt (unit-env ctx)))]
        (if-not (:ok r)
          {:ok false :error (:output r)}
          (loop [i 0]
            (cond
              (running? rt) {:ok true :started? true}
              (> i 100) {:ok false :error (str unit " did not open " (control-path rt))}
              :else (do (sleep-ms 50) (recur (inc i))))))))))

(defn stop!
  "End the session: ecwm and every program started in it."
  [rt]
  (run! ["systemctl" "--user" "stop" (str unit ".service") slice]))

(defn launch-argv
  "systemd-run argv starting `argv` in `cwd` as a program of the desktop: its
   own transient unit (and cgroup) in loom-desktop.slice, nothing inherited
   from the caller but PATH."
  [rt argv cwd path]
  (vec (concat ["systemd-run" "--user" "--collect" "--quiet" (str "--slice=" slice)
                (str "--setenv=WAYLAND_DISPLAY=" display-name)
                (str "--setenv=XDG_RUNTIME_DIR=" rt)]
               (when-not (blank? path) [(str "--setenv=PATH=" path)])
               (when-not (blank? cwd) [(str "--working-directory=" cwd)])
               ["--"]
               argv)))

(defn launch! [rt argv cwd]
  (run! (launch-argv rt argv cwd (env "PATH"))))

;; ── CLI ─────────────────────────────────────────────────────────────────────

(def usage
  "loom-mux desktop — a persistent Wayland session (ecwm) beside your panes

  waypipe ssh work loom-mux desktop     show it in your laptop's Wayland session
  loom-mux desktop attach [--display D] same, on display D (default $WAYLAND_DISPLAY)
  loom-mux desktop status               is it running, attached, how many windows
  loom-mux desktop run CMD [ARGS...]    open a program in it
  loom-mux desktop stop                 end the session and its programs

Panes opened while the desktop runs export WAYLAND_DISPLAY=wayland-loom, so a
GUI program started in any pane opens in the desktop. Closing the window or
losing the connection leaves the session running; attach again to see it.")

(defn- say [& xs] (println (apply str xs)))

(defn attach-cli! [rt args ctx]
  (let [d (host-display args (env "WAYLAND_DISPLAY"))]
    (if (nil? d)
      (do (say "loom-mux desktop: no Wayland display to show the session on.")
          (say "Run it through waypipe from your Wayland session:  waypipe ssh work loom-mux desktop")
          (ec.sys/exit 2))
      (let [host-sock (display-path rt d)
            e (ensure! rt ctx)]
        (when-not (:ok e)
          (say "loom-mux desktop: could not start ecwm: " (:error e))
          (ec.sys/exit 1))
        (let [r (control! rt (str "(attach-host \"" host-sock "\")"))]
          (say "loom-mux desktop: " r)
          (when-not (starts-with? (s r) "attached")
            (ec.sys/exit 1)))
        ;; Stay while the window is up: waypipe ends the connection when we exit.
        (loop []
          (sleep-ms 1000)
          (let [st (status rt)]
            (cond
              (nil? st) (say "loom-mux desktop: ecwm stopped")
              (not (get st :attached)) (say "loom-mux desktop: window closed; the session keeps running")
              (not (ec.io.fs/exists? host-sock)) (control! rt "(detach-host)")
              :else (recur))))))))

(defn describe [st]
  (if (nil? st)
    "desktop: not running — waypipe ssh work loom-mux desktop"
    (str "desktop: " (get st :windows) " window" (if (= 1 (get st :windows)) "" "s") ", "
         (if (get st :attached) (str "shown on " (get st :path)) "not shown — waypipe ssh work loom-mux desktop")
         " (" (get st :width) "x" (get st :height) ")")))

(defn summary [rt] (describe (status rt)))

(defn status-cli! [rt] (say (summary rt)))

(defn open-terminal!
  "Open a terminal in the desktop in `cwd`; returns a status line."
  [rt cwd ctx]
  (let [e (ensure! rt ctx)]
    (if-not (:ok e)
      (str "desktop: could not start ecwm: " (:error e))
      (let [r (launch! rt (terminal-argv) cwd)]
        (if (:ok r) (str "desktop: terminal opened in " cwd) (str "desktop: " (:output r)))))))

(defn run-cli!
  "`ctx`: {:socket :session} of the loom-mux daemon the desktop belongs to."
  [args ctx]
  (let [rt (runtime-dir)
        sub (first args)
        more (vec (rest args))]
    (cond
      (or (nil? sub) (= sub "attach") (= sub "--display"))
      (attach-cli! rt (if (= sub "attach") more (vec args)) ctx)

      (= sub "status") (status-cli! rt)

      (= sub "run")
      (let [argv (if (= "--" (first more)) (vec (rest more)) more)]
        (if (empty? argv)
          (say usage)
          (let [e (ensure! rt ctx)]
            (if-not (:ok e)
              (do (say "loom-mux desktop: could not start ecwm: " (:error e)) (ec.sys/exit 1))
              (let [r (launch! rt argv (ec.sys/cwd))]
                (say (if (:ok r) (str "opened " (first argv) " in the desktop") (:output r))))))))

      (= sub "stop") (let [r (stop! rt)] (say (if (:ok r) "desktop stopped" (:output r))))

      :else (say usage))))
