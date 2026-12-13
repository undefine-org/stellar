;; Loomux conversations: which conversation a pane's agent is in, and its state.
;;
;; A pane is bound to a conversation through the agent's own process, never by
;; guessing from transcript folders ("newest .jsonl in this folder" shows the
;; wrong conversation as soon as two agents share a folder).
;;
;;   Claude  1. its hook record   $XDG_RUNTIME_DIR/work-harness/claude-PID-START.json
;;             (written by work-inbox-hook; follows /clear, /resume, compaction)
;;           2. Claude's own registry ~/.claude/sessions/PID.json, trusted only
;;             when its procStart equals the kernel start time of PID
;;           3. the --session-id loom-mux gave it at launch
;;           otherwise the pane stays unbound.
;;   Codex   the terminal is a client of the shared app-server daemon, so its
;;           process owns no thread. codex_watch.ec listens to the daemon's
;;           broadcasts and `correlate` matches a thread that just became active
;;           to the one Codex pane in that folder that just sent Enter.
;;
;; Everything above the IO section is a function of plain data so
;; test/conversation_test.ec checks it without a daemon, PTYs or agents.

(ns stellar.core.conversation)

(defn- s [v] (if (nil? v) "" (str v)))
(defn- blank? [v] (= 0 (count (trim (s v)))))
(defn has? [hay needle] (let [i (index-of (s hay) (s needle))] (and (some? i) (>= i 0))))

;; ── Pure decisions ───────────────────────────────────────────────────────────

(def alnum-chars "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")

(defn claude-slug
  "Claude's project folder name for `cwd`: every non-alphanumeric becomes '-'."
  [cwd]
  (let [p (s cwd)]
    (loop [i 0 out ""]
      (if (>= i (count p))
        out
        (let [ch (subs p i (+ i 1))]
          (recur (+ i 1) (str out (if (has? alnum-chars ch) ch "-"))))))))

(defn normalize-dir [d]
  (let [v (trim (s d))]
    (if (and (> (count v) 1) (ends-with? v "/")) (subs v 0 (- (count v) 1)) v)))

(defn harness-of-comm
  "The agent a process is, from its kernel comm (the Nix Claude wrapper's
   .claude-unwrapped is truncated to 15 bytes)."
  [comm]
  (let [c (trim (s comm))]
    (cond
      (or (= c "claude") (= c ".claude-unwrapp")) "claude"
      (or (= c "codex") (= c "codex-exec")) "codex"
      :else nil)))

(defn agent-process
  "First agent process in a breadth-first process tree [{:pid :comm}...]."
  [tree]
  (first (keep (fn [e] (when-let [h (harness-of-comm (:comm e))] {:harness h :pid (:pid e)})) tree)))

(defn cmdline-session-id
  "The value of --session-id in a NUL- or space-separated command line."
  [argv]
  (let [parts (vec (filter #(> (count %) 0) (String/split (String/replace (s argv) "\u0000" " ") " ")))]
    (loop [i 0]
      (cond
        (>= i (count parts)) nil
        (starts-with? (nth parts i) "--session-id=") (subs (nth parts i) 13)
        (and (= (nth parts i) "--session-id") (< (+ i 1) (count parts))) (nth parts (+ i 1))
        :else (recur (+ i 1))))))

(defn uuid-v4
  "Format 16 random bytes (given as 32 hex chars + the first byte value) as a v4 UUID."
  [hex variant-byte]
  (let [h (s hex)]
    (str (subs h 0 8) "-" (subs h 8 12) "-4" (subs h 13 16) "-"
         (nth ["8" "9" "a" "b"] (mod variant-byte 4)) (subs h 17 20) "-" (subs h 20 32))))

(defn registry-state [status]
  (cond (= status "busy") "working" (= status "idle") "idle" :else nil))

(defn latest-report
  "Newest of the hook record and Claude's registry as {:state :at}."
  [hook reg]
  (let [h (when (and hook (some? (:state hook))) {:state (:state hook) :at (or (:state-at hook) 0)})
        r (when (and reg (some? (:state reg))) {:state (:state reg) :at (or (:state-at reg) 0)})]
    (cond
      (and h r) (if (> (:at r) (:at h)) r h)
      :else (or h r))))

(def blocked-grace-ms 2500)

(defn agent-state
  "Pane state from what the agent reported, the screen and the current state.
   Returns nil when the agent reported nothing (callers keep screen heuristics).
   A permission prompt stays 'blocked' while it is on screen; once it is gone
   the approved turn is working again."
  [report screen-state cur-state now]
  (when report
    (let [st (:state report)
          age (- now (or (:at report) 0))]
      (cond
        (= screen-state "blocked") "blocked"
        (= st "blocked") (if (< age blocked-grace-ms) "blocked" "working")
        (= st "working") "working"
        (= st "done") "done"
        (= st "error") "error"
        (= st "idle") (if (or (= cur-state "working") (= cur-state "done")) "done" "idle")
        :else nil))))

(defn codex-thread-state
  "App-server ThreadStatus JSON -> pane state."
  [status]
  (let [t (s (get status "type"))
        flags (set (or (get status "activeFlags") []))]
    (cond
      (= t "active") (if (or (contains? flags "waitingOnApproval") (contains? flags "waitingOnUserInput"))
                       "blocked" "working")
      (= t "idle") "idle"
      (= t "systemError") "error"
      :else nil)))

(defn codex-interrupt? [lower-tail]
  ;; The composer, status line, agent list and nested tool output can put
  ;; this above the last six lines. A shortcuts hint coexists with it.
  (and (has? lower-tail "interrupt")
       (some #(and (starts-with? (trim %) "• ")
                   (has? % " • esc to interrupt)"))
             (String/split lower-tail "\n"))))

(defn codex-state
  "Resolve both PTY redraws and process sweeps. Only the latter can finish
   a turn, since a redraw can briefly erase the activity line. Silence is
   never completion. A visible interrupt control can outlive an old binding."
  [daemon screen current sweep?]
  (cond
    (= daemon "blocked") "blocked"
    (= daemon "working") "working"
    (= screen "blocked") "blocked"
    (= screen "working") "working"
    (= daemon "error") "error"
    (and sweep? (or (= daemon "idle") (= screen "ready")))
    (if (contains? #{"working" "done" "blocked"} current) "done" "idle")
    :else current))

(def input-window-ms 4000)

(defn correlate
  "The Codex pane a thread that became active at `at` in folder `cwd` belongs to.
   panes: [{:id :cwd :input-at :thread}]. Only a pane in the same folder that
   sent Enter just before qualifies; two such panes are ambiguous -> nil, unless
   one is already bound to this thread."
  [thread-id cwd at panes]
  (let [dir (normalize-dir cwd)
        cands (filter (fn [p]
                        (and (not (blank? dir)) (= dir (normalize-dir (:cwd p)))
                             (some? (:input-at p))
                             (<= (- at input-window-ms) (:input-at p))
                             (<= (:input-at p) (+ at 500))))
                      panes)]
    (cond
      (= 1 (count cands)) (:id (first cands))
      :else (:id (first (filter #(= thread-id (:thread %)) cands))))))

(defn duplicate-sessions
  "Session ids that more than one live pane is bound to."
  [pairs]
  (set (keep (fn [[sid n]] (when (and (not (blank? sid)) (> n 1)) sid))
             (frequencies (map second pairs)))))

;; ── IO: process identity and the agents' own records ─────────────────────────

(defn proc-start
  "Kernel start time (clock ticks since boot, /proc/PID/stat field 22)."
  [pid]
  (try
    ;; Fields start after the last ")" (comm may contain one); String/split
    ;; is native, unlike a char-by-char walk. Runs per Claude pane per second.
    (let [raw (s (ec.io.fs/read (str "/proc/" pid "/stat")))
          pieces (String/split raw ")")
          parts (vec (filter #(> (count %) 0) (String/split (trim (last pieces)) " ")))]
      (when (and (> (count pieces) 1) (> (count parts) 19)) (nth parts 19)))
    (catch _ nil)))

(defn proc-cwd [pid]
  (try
    (let [r (ec.io.fs/read-link (str "/proc/" pid "/cwd"))
          path (if (vector? r) (when (= :ok (first r)) (second r)) r)]
      (when (and (string? path) (not (blank? path))) (normalize-dir path)))
    (catch _ nil)))

(defn proc-cmdline [pid]
  (try (s (ec.io.fs/read (str "/proc/" pid "/cmdline"))) (catch _ "")))

(defn- env [k] (let [v (try (ec.sys/env k) (catch _ nil))] (when-not (blank? v) v)))

(defn claude-home [] (or (env "CLAUDE_CONFIG_DIR") (str (or (env "HOME") "") "/.claude")))

(defn- own-uid []
  (try
    (let [line (first (filter #(starts-with? % "Uid:") (String/split (s (ec.io.fs/read "/proc/self/status")) "\n")))]
      (first (filter #(> (count %) 0) (String/split (trim (subs line 4)) "\t"))))
    (catch _ "1000")))

(defn binding-dir []
  (str (or (env "XDG_RUNTIME_DIR") (str "/run/user/" (own-uid))) "/work-harness"))

(defn- read-json [path]
  (try (let [v (ec.data.codec.json/decode (s (ec.io.fs/read path)))] (when (map? v) v)) (catch _ nil)))

(defn hook-record [harness pid start]
  (when-let [v (read-json (str (binding-dir) "/" harness "-" pid "-" start ".json"))]
    {:session (get v "session") :transcript (get v "transcript") :cwd (get v "cwd")
     :state (get v "state") :state-at (get v "stateAt") :source (get v "source")}))

(defn claude-registry [pid start]
  (when-let [v (read-json (str (claude-home) "/sessions/" pid ".json"))]
    (when (= (s (get v "procStart")) (s start))
      {:session (get v "sessionId") :cwd (get v "cwd")
       :state (registry-state (get v "status")) :state-at (get v "statusUpdatedAt")})))

(defn transcript-path
  "The transcript of `session`, under the folder Claude uses for `cwd`."
  [session cwd]
  (when (and (not (blank? session)) (not (blank? cwd)))
    (let [p (str (claude-home) "/projects/" (claude-slug cwd) "/" session ".jsonl")]
      (when (try (ec.io.fs/file? p) (catch _ false)) p))))

(defn claude-conversation
  "What the Claude process `pid` reports about itself, or nil when it can't be
   told apart from others (never a folder guess)."
  [pid]
  (when-let [start (proc-start pid)]
    (let [hook (hook-record "claude" pid start)
          reg (claude-registry pid start)
          ;; Claude rewrites its registry on /clear and /resume too; the newer report wins.
          use-reg? (and reg (or (nil? hook)
                                (and (not= (:session reg) (:session hook))
                                     (> (or (:state-at reg) 0) (or (:state-at hook) 0)))))
          launched (cmdline-session-id (proc-cmdline pid))
          session (cond use-reg? (:session reg) hook (:session hook) :else launched)
          cwd (or (when hook (:cwd hook)) (when reg (:cwd reg)) (proc-cwd pid))
          transcript (or (when (and hook (= session (:session hook)) (not (blank? (:transcript hook)))
                                    (try (ec.io.fs/file? (:transcript hook)) (catch _ false)))
                           (:transcript hook))
                         (transcript-path session cwd))]
      (when-not (blank? session)
        {:harness "claude" :pid pid :session session :transcript transcript :cwd cwd
         :via (cond use-reg? "claude-registry" hook "hook" :else "launch")
         :report (latest-report (when (and hook (= (:session hook) session)) hook)
                                (when (and reg (= (:session reg) session)) reg))}))))

(defn new-session-id []
  (let [r (ec.io.crypto/rand-bytes 16)]
    (uuid-v4 (ec.io.crypto/hex-encode r) (ec.data.bytes/at r 8))))
