;; Loomux session rescue: reopen the agent conversations a daemon crash killed.
;;
;; The daemon records which Claude / Codex conversation runs in each pane
;; (`record!`, every few seconds and on every tab close) to
;;   ~/.local/state/loom-mux/rescue/<session>.json
;; A new daemon generation archives the previous generation's file at boot
;; (`archive-previous!`). Whatever that archive lists and is not running now was
;; lost in the restart: `plan` finds it, the daemon reopens it with
;; `claude --resume ID` / `codex resume ID` in the original folder.
;;
;; Tabs you close yourself leave the record before any crash, so they are never
;; brought back. Restarts that re-adopt panes (upgrades, fd store) lose nothing,
;; so their archive plans nothing.
;;
;; The decisions (`lost-sessions`, `pick-loss`, `resume-argv`, ID parsing) are
;; pure and checked by test/rescue_test.ec; the rest reads /proc and the agents'
;; own session files.

(ns stellar.core.rescue)

(def keep-archives 30)
(def record-every-ms 10000)

(defn- s [v] (if (nil? v) "" (str v)))
(defn- now-ms []
  (try (ec.lang.time/system-time :millisecond) (catch _ 0)))
(defn- parse-int [x]
  (let [p (try (Integer/parse (s x) 10) (catch _ nil))]
    (cond (int? p) p
          (and (tuple? p) (int? (elem p 0))) (elem p 0)
          :else 0)))

;; ── Pure decisions ──────────────────────────────────────────────────────────

(defn uuid? [v]
  (let [t (s v)]
    (and (= 36 (count t))
         (= "-" (subs t 8 9)) (= "-" (subs t 13 14))
         (= "-" (subs t 18 19)) (= "-" (subs t 23 24)))))

(defn- arg-after [argv flags]
  (loop [i 0]
    (cond
      (>= (+ i 1) (count argv)) nil
      (contains? flags (nth argv i)) (let [v (nth argv (+ i 1))] (when (uuid? v) v))
      :else (recur (+ i 1)))))

(defn argv-base [argv]
  (let [a (s (first argv))
        parts (String/split a "/")]
    (s (last parts))))

(defn codex-argv? [argv]
  (or (= "codex" (argv-base argv))
      (and (> (count argv) 1) (ends-with? (s (nth argv 1)) "/codex"))))

(defn claude-argv? [argv]
  (contains? #{"claude" ".claude-unwrapped" ".claude-unwrapp"} (argv-base argv)))

(defn codex-resume-id [argv] (arg-after argv #{"resume"}))
(defn claude-resume-id [argv] (arg-after argv #{"--resume" "-r"}))

(defn yolo? [argv]
  (boolean (some #(contains? #{"--dangerously-skip-permissions"
                               "--dangerously-bypass-approvals-and-sandbox"} %)
                 argv)))

(defn resume-argv
  "The command that reopens a recorded session: [cmd args]."
  [entry]
  (if (= "codex" (:harness entry))
    ["codex" (vec (concat (if (:yolo entry) ["--dangerously-bypass-approvals-and-sandbox"] [])
                          ["resume" (:id entry)]))]
    ["claude" (vec (concat (if (:yolo entry) ["--dangerously-skip-permissions"] [])
                           ["--resume" (:id entry)]))]))

(defn record-key
  "What makes two records different enough to write again."
  [sessions]
  (vec (sort (map #(str (:id %) "|" (:name %) "|" (:cwd %)) sessions))))

(defn lost-sessions
  "Sessions an archive lists that are not running anywhere now."
  [archive live-ids]
  (vec (filter #(not (contains? live-ids (:id %))) (or (:sessions archive) []))))

(defn pick-loss
  "Newest archive (archives newest first) that lost something and has not been
   rescued yet. Returns {:archive .. :lost [..]} or nil."
  [archives live-ids restored]
  (loop [xs archives]
    (when (seq xs)
      (let [a (first xs)
            lost (lost-sessions a live-ids)]
        (if (and (seq lost) (not (contains? restored (:file a))))
          {:archive a :lost lost}
          (recur (rest xs)))))))

;; ── Files ───────────────────────────────────────────────────────────────────

(defn- home [] (or (ec.sys/env "HOME") "/tmp"))

(defn state-dir []
  (let [x (ec.sys/env "XDG_STATE_HOME")]
    (str (if (and (string? x) (> (count x) 0)) x (str (home) "/.local/state"))
         "/loom-mux/rescue")))

(defn current-path [session] (str (state-dir) "/" session ".json"))

(defn- read-json [path]
  (try (ec.data.codec.json/decode (str (ec.io.fs/read path))) (catch _ nil)))

(defn- write-json! [path v]
  (let [tmp (str path ".tmp")]
    (ec.io.fs/mkdir-p (state-dir))
    (ec.io.fs/write tmp (ec.data.codec.json/encode v))
    (ec.io.fs/rename tmp path)))

(defn- entry-from-json [m]
  {:harness (s (get m "harness")) :id (s (get m "id")) :cwd (s (get m "cwd"))
   :name (s (get m "name")) :yolo (boolean (get m "yolo"))
   :tab (s (get m "tab")) :pane (s (get m "pane"))})

(defn- record-from-json [file m]
  (when (map? m)
    {:file file
     :gen (s (get m "gen"))
     :ts (or (get m "ts") 0)
     :sessions (vec (keep #(when (uuid? (get % "id")) (entry-from-json %))
                          (or (get m "sessions") [])))}))

(defn- ls [dir] (try (vec (ec.io.fs/ls dir)) (catch _ [])))

(defn archives
  "Archived generations of SESSION, newest first."
  [session]
  (let [prefix (str session "--")
        names (filter #(and (starts-with? % prefix) (ends-with? % ".json")) (ls (state-dir)))]
    (vec (sort-by #(- 0 (:ts %))
                  (keep #(record-from-json % (read-json (str (state-dir) "/" %))) names)))))

(defn restored-files [session]
  (let [raw (try (str (ec.io.fs/read (str (state-dir) "/" session ".restored"))) (catch _ ""))]
    (set (filter #(> (count %) 0) (String/split raw "\n")))))

(defn mark-restored! [session file]
  (let [p (str (state-dir) "/" session ".restored")
        prev (try (str (ec.io.fs/read p)) (catch _ ""))]
    (ec.io.fs/write p (str prev file "\n"))))

(def *booted-at* (atom 0))

(defn archive-previous!
  "At daemon boot: keep the previous generation's record as an archive."
  [session gen]
  (reset! *booted-at* (now-ms))
  (let [cur (record-from-json nil (read-json (current-path session)))]
    (when (and cur (not= (:gen cur) gen) (seq (:sessions cur)))
      (try (ec.io.fs/rename (current-path session)
                         (str (state-dir) "/" session "--" (:ts cur) ".json"))
           (catch _ nil)))
    (doseq [old (drop keep-archives (archives session))]
      (try (ec.io.fs/rm (str (state-dir) "/" (:file old))) (catch _ nil)))))

;; ── Reading the agents out of /proc ─────────────────────────────────────────

(defn- proc-argv [pid]
  (try (vec (filter #(> (count %) 0)
                    (String/split (str (ec.io.fs/read (str "/proc/" pid "/cmdline"))) "\u0000")))
       (catch _ [])))

(defn- proc-children [pid]
  (try (vec (keep #(let [n (parse-int %)] (when (> n 0) n))
                  (String/split (trim (str (ec.io.fs/read (str "/proc/" pid "/task/" pid "/children")))) " ")))
       (catch _ [])))

(defn- alive? [pid] (ec.io.fs/exists? (str "/proc/" pid)))

(defn- claude-session-file [pid]
  (let [m (read-json (str (home) "/.claude/sessions/" pid ".json"))]
    (when (and (map? m) (uuid? (get m "sessionId")))
      {:id (get m "sessionId") :cwd (s (get m "cwd"))})))

(defn- head-of [path]
  (let [r (try (ec.sys/cmd "head" ["-c" "8192" path]) (catch _ nil))]
    (cond (vector? r) (s (first r)) (string? r) r :else "")))

(defn- json-str-field [txt field]
  (let [k (str "\"" field "\":\"")
        i (index-of txt k)]
    (when (and (some? i) (>= i 0))
      (let [start (+ i (count k))
            rest-txt (subs txt start)
            j (index-of rest-txt "\"")]
        (when (and (some? j) (> j 0)) (subs rest-txt 0 j))))))

(defn- codex-rollouts
  "Rollout files of the last few days: [{:path :id :mtime}]."
  []
  (let [root (str (home) "/.codex/sessions")
        days (take-last 3
                        (vec (mapcat (fn [y]
                                       (mapcat (fn [m]
                                                 (map #(str root "/" y "/" m "/" %)
                                                      (sort (ls (str root "/" y "/" m)))))
                                               (take-last 2 (sort (ls (str root "/" y))))))
                                     (take-last 2 (sort (ls root))))))]
    (vec (mapcat (fn [d]
                   (keep (fn [f]
                           (when (ends-with? f ".jsonl")
                             (let [id (subs f (max 0 (- (count f) 42)) (- (count f) 6))
                                   st (try (ec.io.fs/stat (str d "/" f)) (catch _ nil))]
                               (when (uuid? id)
                                 {:path (str d "/" f) :id id
                                  :mtime (if (vector? st) (or (:mtime (nth st 1)) 0) 0)}))))
                         (ls d)))
                 days))))

(def *rollout-cwd* (atom {}))   ;; path -> cwd from its session_meta line
(def *pane-codex* (atom {}))    ;; "pid" -> codex session id, once found

(defn- rollout-cwd [path]
  (or (get @*rollout-cwd* path)
      (let [c (s (json-str-field (head-of path) "cwd"))]
        (swap! *rollout-cwd* assoc path c)
        c)))

(defn- fresh-codex-id
  "A codex started without `resume ID`: its newest rollout in this folder."
  [pid cwd claimed]
  (or (get @*pane-codex* (str pid))
      (let [cands (sort-by #(- 0 (:mtime %))
                           (filter #(and (not (contains? claimed (:id %)))
                                         (= cwd (rollout-cwd (:path %))))
                                   (codex-rollouts)))
            id (:id (first cands))]
        (when id (swap! *pane-codex* assoc (str pid) id))
        id)))

(defn pane-session
  "The conversation running in a pane (searching its process tree), or nil."
  [pane claimed]
  (loop [todo [[(:pid pane) 0]] seen 0]
    (when (and (seq todo) (< seen 40))
      (let [[pid depth] (first todo)
            more (vec (rest todo))
            argv (proc-argv pid)
            cl (claude-session-file pid)]
        (cond
          (some? cl)
          {:harness "claude" :id (:id cl) :cwd (if (> (count (:cwd cl)) 0) (:cwd cl) (:cwd pane))
           :yolo (yolo? argv)}

          (and (claude-argv? argv) (some? (claude-resume-id argv)))
          {:harness "claude" :id (claude-resume-id argv) :cwd (:cwd pane) :yolo (yolo? argv)}

          (codex-argv? argv)
          (let [id (or (codex-resume-id argv) (fresh-codex-id pid (:cwd pane) claimed))]
            (when id {:harness "codex" :id id :cwd (:cwd pane) :yolo (yolo? argv)}))

          :else
          (recur (into more (if (< depth 4) (map (fn [k] [k (+ depth 1)]) (proc-children pid)) []))
                 (+ seen 1)))))))

(defn capture
  "PANES: [{:pid :cwd :name :tab :pane}] -> recorded sessions."
  [panes]
  (loop [xs panes claimed #{} acc []]
    (if (empty? xs)
      acc
      (let [p (first xs)
            e (when (> (parse-int (:pid p)) 0) (try (pane-session p claimed) (catch _ nil)))]
        (if (and e (not (contains? claimed (:id e))))
          (recur (rest xs) (conj claimed (:id e))
                 (conj acc (assoc e :name (s (:name p)) :tab (s (:tab p)) :pane (s (:pane p)))))
          (recur (rest xs) claimed acc))))))

(def *last-key* (atom nil))

(defn record!
  "Write the live sessions of this daemon generation when they changed, or when
   another process (a scratch daemon on the same session) wrote the file."
  [session gen panes]
  (let [sessions (capture panes)
        k [gen (record-key sessions)]
        on-disk (s (get (read-json (current-path session)) "gen"))]
    (when (or (not= k @*last-key*) (not= on-disk gen))
      (write-json! (current-path session) {:gen gen :ts (now-ms) :sessions sessions})
      (reset! *last-key* k))
    (count sessions)))

(defn live-ids
  "Conversations running anywhere on this account, in loom or not."
  [panes]
  (let [cdir (str (home) "/.claude/sessions")
        claude (keep (fn [f]
                       (when (ends-with? f ".json")
                         (let [pid (parse-int (subs f 0 (- (count f) 5)))]
                           (when (and (> pid 0) (alive? pid))
                             (:id (claude-session-file pid))))))
                     (ls cdir))
        codex (keep (fn [d]
                      (let [pid (parse-int d)]
                        (when (> pid 0)
                          (let [argv (proc-argv pid)]
                            (when (codex-argv? argv) (codex-resume-id argv))))))
                    (ls "/proc"))]
    (set (concat claude codex (map :id (capture panes))))))

;; ── Planning ────────────────────────────────────────────────────────────────

(defn plan
  "What a rescue would reopen: {:archive name :ts :lost [..] :running n} or nil."
  [session panes]
  (let [live (live-ids panes)
        hit (pick-loss (archives session) live (restored-files session))]
    (when hit
      {:archive (:file (:archive hit)) :ts (:ts (:archive hit))
       :lost (:lost hit)
       :running (- (count (:sessions (:archive hit))) (count (:lost hit)))})))

(defn plan-from [session file panes]
  (let [a (record-from-json file (read-json (str (state-dir) "/" file)))]
    (when a
      (let [lost (lost-sessions a (live-ids panes))]
        {:archive file :ts (:ts a) :lost lost
         :running (- (count (:sessions a)) (count lost))}))))

(defn scan-transcripts
  "No record to go by (first run, wiped state): conversations whose transcript
   was written in the MINUTES before this daemon started and that are not
   running now. A guess; preview it with --dry-run."
  [minutes panes]
  (let [end-s (+ 5 (quot (if (> @*booted-at* 0) @*booted-at* (now-ms)) 1000))
        start-s (- end-s (* 60 (max 1 minutes)))
        in-window? (fn [path]
                     (let [st (try (ec.io.fs/stat path) (catch _ nil))
                           mt (if (vector? st) (or (:mtime (nth st 1)) 0) 0)]
                       (and (>= mt start-s) (<= mt end-s))))
        proot (str (home) "/.claude/projects")
        claude (vec (mapcat
                     (fn [d]
                       (keep (fn [f]
                               (let [path (str proot "/" d "/" f)
                                     id (when (ends-with? f ".jsonl") (subs f 0 (- (count f) 6)))]
                                 (when (and (uuid? id) (in-window? path))
                                   (let [cwd (json-str-field (head-of path) "cwd")]
                                     (when cwd
                                       {:harness "claude" :id id :cwd cwd :yolo true
                                        :name (str "claude·" (last (String/split cwd "/")))})))))
                             (ls (str proot "/" d))))
                     (ls proot)))
        codex (vec (keep (fn [r]
                           (when (and (>= (:mtime r) start-s) (<= (:mtime r) end-s))
                             {:harness "codex" :id (:id r) :cwd (rollout-cwd (:path r)) :yolo true
                              :name "codex"}))
                         (codex-rollouts)))
        live (live-ids panes)
        all (concat claude codex)]
    {:archive nil :ts (* 1000 end-s)
     :lost (vec (filter #(not (contains? live (:id %))) all))
     :running (count (filter #(contains? live (:id %)) all))}))
