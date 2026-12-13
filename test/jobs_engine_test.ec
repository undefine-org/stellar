;; Loomux jobs engine — end-to-end against a stub stellar.core (no daemon, no PTY,
;; no network). Run with test/run-jobs-engine.sh, which points
;; LOOM_JOBS_FILE / LOOM_JOBS_STATE at a scratch folder.

(ns stellar.core)
(defn socket-path-for [_] "/tmp/unused")
(def *state* (atom {:rows 40 :cols 120 :tabs []}))
(def *created* (atom []))
(def *sent* (atom []))
(def *registered* (atom {}))
(defn now-ms [] (ec.lang.time/system-time :millisecond))
(defn create-tab! [name cmd args cwd focus? herdr meta]
  (let [n (+ 1 (count @*created*))
        tab {:id (str "t" n) :name name :active-pane (str "p" n)
             :panes [{:id (str "p" n) :state "working" :pty-id n}]}]
    (swap! *created* conj {:name name :cmd cmd :args args :cwd cwd :focus? focus? :meta meta})
    (swap! *state* update :tabs conj tab)
    tab))
(defn send! [pane text] (swap! *sent* conj text) true)
(defn notify! [m] m)
(defn set-status-msg! [m] m)
(defn focus-tab! [id] id)
(defn open-peek-overlay! [p] (swap! *registered* assoc :peek p))
(defn def-watchdog! [id spec] (swap! *registered* assoc-in [:watchdog id] spec))
(defn def-command! [id spec] (swap! *registered* assoc-in [:command id] spec))
(defn def-work-card! [id spec] (swap! *registered* assoc-in [:card id] spec))
(defn def-hook! [ev id f] (swap! *registered* assoc-in [:hook ev id] f))

(ns stellar.test.jobs-engine
  (:require [stellar.core.jobs :as jobs]
            [stellar.core.org-jobs :as oj]))

(def *passed* (atom 0))
(def *failed* (atom 0))
(defn check! [ok? label]
  (if ok? (swap! *passed* + 1)
      (do (swap! *failed* + 1) (println (str "  [FAIL] " label)))))

(defn tick! [] (reset! jobs/*last-tick* 0) (jobs/tick!))
(defn wait-for [pred]
  (loop [i 0]
    (cond (pred) true
          (> i 100) false
          :else (do (ec.sys/cmd "sleep" ["0.05"]) (recur (+ i 1))))))

(def scratch (ec.sys/env "LOOM_JOBS_STATE"))
(def jobs-file (ec.sys/env "LOOM_JOBS_FILE"))

(def prs
  "[{\"number\":7,\"title\":\"Fix retries\",\"html_url\":\"https://x/7\",\"draft\":false,\"author_association\":\"OWNER\",\"user\":{\"login\":\"timinou\"},\"head\":{\"sha\":\"abcdef1234\"},\"base\":{\"ref\":\"main\"},\"labels\":[]},
    {\"number\":8,\"title\":\"WIP\",\"html_url\":\"https://x/8\",\"draft\":true,\"author_association\":\"OWNER\",\"user\":{\"login\":\"timinou\"},\"head\":{\"sha\":\"1111111\"},\"base\":{\"ref\":\"main\"},\"labels\":[]},
    {\"number\":9,\"title\":\"Drive-by\",\"html_url\":\"https://x/9\",\"draft\":false,\"author_association\":\"CONTRIBUTOR\",\"user\":{\"login\":\"stranger\"},\"head\":{\"sha\":\"2222222\"},\"base\":{\"ref\":\"main\"},\"labels\":[]}]")

(ec.io.fs/mkdir-p scratch)
(ec.io.fs/write (str scratch "/prs.json") prs)
(ec.io.fs/write (str (jobs/jobs-dir) "/review.tpl.ec.org")
             "#+title: PR #{{{number}}} — {{{title}}}\n:PROPERTIES:\n:VERDICT:\n:END:\n* TL;DR\n* Findings\n")
(ec.io.fs/write jobs-file
  (str "#+TODO: ACTIVE PAUSED | OFF\n#+PROPERTY: AGENT claude\n#+FILETAGS: :read_only:\n\n"
       "* ACTIVE [#A] Review PRs                      :review:\n"
       "  :PROPERTIES:\n  :SOURCE: fake-prs\n  :REPO: o/r\n  :EVERY: 1m\n"
       "  :MATCH: author_association={OWNER\\|MEMBER}-draft\n  :MAX_LIVE: 1\n"
       "  :REPORT: review.tpl.ec.org\n  :PUBLISH: fake-publish\n  :END:\n"
       "  Review PR #{{{number}}} \"{{{title}}}\" by {{{author}}} on {{{property(REPO)}}}.\n\n"
       "* PAUSED Nightly thing\n  SCHEDULED: <2026-01-01 Thu 02:00 +1d>\n  Do it.\n"))

(jobs/register-builtins!)
(jobs/def-source! "fake-prs"
  {:poll (fn [j] (str "cat " (jobs/sh-quote (str scratch "/prs.json"))))
   :items (fn [j data] (mapv #(jobs/pr-item (get (:props j) "REPO") %) data))
   :fetch (fn [j n] (jobs/pr-item (get (:props j) "REPO")
                                  (first (filter #(= n (get % "number")) (ec.data.codec.json/decode prs)))))
   :prepare (fn [j r] {:cwd (str (:dir r) "/worktree")
                       :script (str "mkdir -p " (jobs/sh-quote (str (:dir r) "/worktree")))})})
(jobs/def-publisher! "fake-publish"
  {:command (fn [r j] "test -s comment.md && echo posted")})

(jobs/install! jobs-file {:trusted-local true})
(check! (get-in @stellar.core/*registered* [:watchdog :loom-jobs]) "installs a watchdog tick")
(check! (get-in @stellar.core/*registered* [:command "jobs"]) "installs the jobs command")
(check! (= 2 (count (jobs/jobs))) "reads both jobs")
(check! (empty? (:problems @jobs/*doc*)) (str "no problems: " (:problems @jobs/*doc*)))

;; poll → runs
(tick!)
(check! (contains? @jobs/*polls* "review-prs") "first tick starts a background poll")
(check! (wait-for #(ec.io.fs/exists? (str scratch "/job-polls/review-prs.json"))) "the poll finishes")
(tick!)
(let [rs (jobs/runs)]
  (check! (= 1 (count rs)) (str "only the trusted, non-draft PR becomes a run, got " (count rs)))
  (check! (= "o/r#7@abcdef1234" (:key (first rs))) "run key is repo#number@full head")
  (check! (= 3 (count (:items (get @jobs/*last-items* "review-prs")))) "dry-run sees all polled items"))

;; queued → running (same tick starts it)
(let [r (first (jobs/runs))
      created (first @stellar.core/*created*)]
  (check! (= "RUNNING" (:state r)) (str "the run starts, state " (:state r)))
  (check! (= "sh" (:cmd created)) "session runs launch.sh")
  (check! (= false (:focus? created)) "a job never steals focus")
  (check! (= "claude" (get-in created [:meta :harness])) "harness is the agent's")
  (let [prompt (ec.io.fs/read (str (:dir r) "/prompt.md"))
        launch (ec.io.fs/read (str (:dir r) "/launch.sh"))
        report (ec.io.fs/read (str (:dir r) "/report.ec.org"))]
    (check! (String/contains? prompt "Review PR #7 \"Fix retries\" by timinou on o/r.") "prompt macros expand")
    (check! (String/contains? prompt "comment.md") "publishing jobs ask for comment.md")
    (check! (String/contains? launch "--permission-mode dontAsk") "read-only by default")
    (check! (String/contains? launch "--restricted --strict-mcp-config") "project settings and MCP servers of the PR never load")
    (check! (String/contains? launch "claude-trust.py") "launch accepts folder trust for its own worktree")
    (check! (String/contains? launch (str "Edit(/" (:dir r) "/**)")) "may write only its run folder")
    (check! (String/contains? launch "/worktree") "runs in the worktree")
    (check! (starts-with? report "#+title: PR #7 — Fix retries") "report skeleton from :REPORT:")
    (check! (ec.io.fs/exists? (str (:dir r) "/job.ec.org")) "the job's source is kept with the run")
    (check! (String/contains? (ec.io.fs/read (str (:dir r) "/run.ec.org")) "* RUNNING [#A]") "run.ec.org shows the state")))

;; idempotent: a second poll does not duplicate
(jobs/poll-now!)
(tick!)
(wait-for #(ec.io.fs/exists? (str scratch "/job-polls/review-prs.json")))
(tick!)
(check! (= 1 (count (jobs/runs))) "a seen key never runs twice")

;; reload from disk keeps the same picture
(jobs/load-runs!)
(check! (= "RUNNING" (:state (first (jobs/runs)))) "state survives a reload from disk")

;; the session finishes with a report → REVIEW
(let [r (first (jobs/runs))]
  (ec.io.fs/write (str (:dir r) "/report.ec.org")
               "#+title: PR #7 — Fix retries\n:PROPERTIES:\n:VERDICT: changes-requested\n:END:\n* TL;DR\nRetries forever.\n* Findings\n** TODO [#A] Unbounded retry\n")
  (ec.io.fs/write (str (:dir r) "/comment.md") "Retries forever.")
  (swap! stellar.core/*state* update :tabs (fn [ts] (mapv (fn [t] (update t :panes (fn [ps] (mapv #(assoc % :state "done") ps)))) ts)))
  (tick!)
  (check! (= "REVIEW" (:state (jobs/run (:id r)))) "a settled session with a report goes to REVIEW")
  (let [ag (ec.io.fs/read (jobs/agenda-path))]
    (check! (String/contains? ag "* REVIEW [#A] PR #7 — Fix retries") "agenda lists it")
    (check! (String/contains? ag ":VERDICT: changes-requested") "agenda shows the verdict")
    (check! (String/contains? ag "*** TODO [#A] Unbounded retry") "agenda inlines the findings"))
  (check! (= (:id r) (:id (jobs/top-review))) "it is the top review")
  ;; morning hook opens the agenda once
  ((get-in @stellar.core/*registered* [:hook :on-client-attach :loom-jobs-morning]) {})
  (check! (= (jobs/agenda-path) (:peek @stellar.core/*registered*)) "first attach of the day opens the agenda")
  ;; publish
  (let [res (jobs/publish!)]
    (check! (:ok res) (str "publish starts: " res))
    (check! (= "PUBLISHING" (:state (jobs/run (:id r)))) "publishing state"))
  (wait-for #(ec.io.fs/exists? (str (:dir r) "/publish.out")))
  (tick!)
  (check! (= "PUBLISHED" (:state (jobs/run (:id r)))) "published after the capability succeeds")
  (check! (String/contains? (ec.io.fs/read (str (:dir r) "/run.ec.org")) "- State \"PUBLISHED\" from \"PUBLISHING\"")
          "logbook records it")
  (check! (nil? (jobs/top-review)) "nothing left to review"))

;; the agenda opens in the editor, and edits made there act on runs
(let [r (first (filter #(= (:state %) "PUBLISHED") (jobs/runs)))]
  (check! (some? r) "there is a published run to start from"))
(jobs/run-item! "review-prs" 7)
(tick!)
(let [r (last (jobs/runs))]
  (ec.io.fs/write (str (:dir r) "/report.ec.org")
               "#+title: PR #7\n:PROPERTIES:\n:VERDICT: comment\n:END:\n* TL;DR\nFine.\n")
  (swap! stellar.core/*state* update :tabs (fn [ts] (mapv (fn [t] (update t :panes (fn [ps] (mapv #(assoc % :state "done") ps)))) ts)))
  (tick!)
  (check! (= "REVIEW" (:state (jobs/run (:id r)))) "second run reaches REVIEW")
  (ec.io.fs/write (str scratch "/fake-ec") "") (ec.io.fs/write (str scratch "/fake-app.ec") "")
  (reset! jobs/*editor* {:ec (str scratch "/fake-ec") :app (str scratch "/fake-app.ec")})
  (swap! stellar.core/*state* assoc :active-tab "t1")
  (jobs/open-agenda!)
  (let [created (last @stellar.core/*created*)]
    (check! (= "📄 runs" (:name created)) "the agenda opens as an editor tab")
    (check! (:focus? created) "the editor tab takes focus")
    (check! (String/contains? (nth (:args created) 1) "--file") "the editor gets the agenda file")
    (check! (some? @jobs/*agenda-session*) "an agenda session is open"))
  ;; edit the text of the entry, then save: the report follows
  (let [ag (ec.io.fs/read (jobs/agenda-path))]
    (ec.io.fs/write (jobs/agenda-path) (String/replace ag "Fine." "Fine, with one nit.")))
  (tick!)
  (check! (String/contains? (ec.io.fs/read (str (:dir r) "/report.ec.org")) "Fine, with one nit.") "an edited entry rewrites the report")
  (check! (String/contains? (ec.io.fs/read (str (:dir r) "/report.ec.org")) ":VERDICT: comment") "the report keeps its header")
  ;; change its state, then save: the run follows
  (let [ag (ec.io.fs/read (jobs/agenda-path))]
    (ec.io.fs/write (jobs/agenda-path) (String/replace ag "* REVIEW" "* DISMISSED")))
  (tick!)
  (check! (= "DISMISSED" (:state (jobs/run (:id r)))) "DISMISSED in the agenda dismisses the run")
  ;; closing the editor returns to where you were and refreshes the agenda
  (let [sess @jobs/*agenda-session*]
    (swap! stellar.core/*state* update :tabs (fn [ts] (vec (remove #(= (:id %) (:tab sess)) ts))))
    (swap! stellar.core/*state* update :tabs conj {:id "t1" :panes []})
    (tick!)
    (check! (nil? @jobs/*agenda-session*) "the session ends with the tab")
    (check! (not (String/contains? (ec.io.fs/read (jobs/agenda-path)) "PR #7 — Fix retries  :review")) "the agenda is regenerated")))
(swap! stellar.core/*state* update :tabs (fn [ts] (vec (remove #(= (:id %) "t1") ts))))

;; a session that dies without a report fails
(jobs/run-item! "review-prs" 7)
(let [r (last (jobs/runs))]
  (check! (String/contains? (:key r) "~manual-") "run-item! forces a manual run"))
(tick!)
(let [r (last (jobs/runs))]
  (check! (= "RUNNING" (:state r)) "manual run starts")
  (swap! stellar.core/*state* assoc :tabs [])
  (tick!)
  (check! (= "FAILED" (:state (jobs/run (:id r)))) "a vanished session without a report fails"))

;; paused scheduled job never runs; status renders
(check! (not-any? #(= (:job %) "nightly-thing") (jobs/runs)) "a PAUSED job does not run")
(check! (String/contains? (jobs/status-line) "to review") "status line")
(check! (= "review-prs" (:job (jobs/dry-run "review-prs"))) "dry-run")

(let [j (assoc (jobs/job "review-prs") :props
               {"SOURCE" "github-prs" "REPO" "o/r" "RUNTIME" "ecvm"
                "PACKAGES" "nodejs chromium" "ALLOW" "pr.comment pr.suggest"})
      item (jobs/pr-item "o/r" {"number" 12 "title" "Run this"
                                "head" {"sha" "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}
                                "base" {"sha" "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"}})]
  (check! (empty? (oj/review-problems j)) "ECVM policy accepted")
  (doseq [bad [(assoc j :tags ["full_access"]) (assoc-in j [:props "ALLOW"] "pr.merge")
               (assoc-in j [:props "AGENT"] "codex") (assoc-in j [:props "RUNTIME"] "host")
               (assoc-in j [:props "PACKAGES"] "--impure")
               (assoc-in j [:props "ALLOW"] "pr.suggest")]]
    (check! (seq (oj/review-problems bad)) (str "reject unsafe runtime or grant " bad)))
  (check! (jobs/policy-error j) "agenda alone cannot authorize reviews")
  (reset! jobs/*policies* {"review-prs" {:repo "o/r" :packages ["nodejs" "chromium"] :allow ["pr.comment" "pr.suggest"] :commands 1}})
  (check! (jobs/policy-error (assoc-in j [:props "REPO"] "other/repo")) "repository bound")
  (check! (jobs/policy-error (assoc-in j [:props "PACKAGES"] "unknown")) "packages bounded")
  (jobs/create-run! j item)
  (swap! jobs/*policies* assoc-in ["review-prs" :commands] 10)
  (let [r (last (jobs/runs))
        d (:dir r)]
    (check! (try (jobs/start-run! r (assoc-in j [:props "RUNTIME"] "")) false (catch _ true)) "cannot downgrade isolation")
    (check! (try (jobs/start-run! r j) false (catch _ true)) "missing ECVM adapter blocks launch")
    (ec.io.fs/mkdir-p (ec.sys/env "LOOMUX_ECVM"))
    (ec.io.fs/write (str (ec.sys/env "LOOMUX_ECVM") "/review-run") "# stub")
    (check! (try (jobs/start-run! r j) false (catch _ true)) "missing native SDK blocks launch")
    (let [sdk (str (ec.sys/env "STELLAR_ECVM_SDK") "/scripts")]
      (ec.io.fs/mkdir-p sdk)
      (ec.io.fs/write (str sdk "/with-workspace") "# stub"))
    (jobs/start-run! r j)
    (let [launch (ec.io.fs/read (str d "/launch.sh"))
          prompt (ec.io.fs/read (str d "/prompt.md"))]
      (check! (= "ecvm" (oj/fact-value (:facts (jobs/run (:id r))) "worker")) "detached VM worker")
      (check! (String/contains? launch "claude -p ") "no interactive prompt")
      (check! (not (String/contains? launch "claude-trust.py")) "no host trust change")
      (check! (String/contains? launch "--tools ''") "disable host tools")
      (check! (String/contains? launch "mcp__review__shell") "guest tool allowed")
      (check! (not (String/contains? launch "worktree add")) "no host checkout")
      (check! (String/contains? prompt "review-base...HEAD") "use pinned base")
      (check! (not (String/contains? prompt "Do not push")) "publishing instructions consistent")
      (check! (= 0 (second (ec.sys/cmd "sh" ["-n" (str d "/launch.sh")]))) "valid launch")
      (let [before (ec.io.fs/read jobs-file)
            live "* ACTIVE Review PRs\n:PROPERTIES:\n:SOURCE: github-prs\n:REPO: o/r\n:RUNTIME: ecvm\n:ALLOW: pr.comment pr.suggest\n:END:\nReview."
            request (merge (:vars r) {"run" (:id r) "attempt" (oj/fact-value (:facts (jobs/run (:id r))) "attempt")})
            ask (fn [act] (:ok (jobs/authorize-review! (assoc request "action" act))))]
        (ec.io.fs/write jobs-file live)
        (check! (ask "guest.shell") "granted guest command")
        (check! (not (ask "guest.shell")) "command quota")
        (check! (ask "pr.comment") "authorized without prompt")
        (check! (not (ask "pr.push")) "push requires explicit grant")
        (check! (not (ask "pr.merge")) "unknown operation denied")
        (check! (not (:ok (jobs/authorize-review! (assoc request "action" "draft" "attempt" "old")))) "stale attempt")
        (ec.io.fs/write jobs-file (String/replace live "pr.comment pr.suggest" ""))
        (check! (not (ask "pr.comment")) "live revocation")
        (check! (ask "draft") "draft still works")
        (ec.io.fs/write jobs-file before))
      (ec.io.fs/write (str d "/review.sent") "mock")
      (tick!)
      (check! (= "PUBLISHED" (:state (jobs/run (:id r)))) "posted reviews leave the queue"))))

(reset! jobs/*policies* {})
;; Queue A, edit both source and included files, then dispatch after restart.
(let [dir (jobs/jobs-dir)
      inc-path (str dir "/piece.txt")
      j (assoc (jobs/job "review-prs") :body "original\n#+INCLUDE: \"piece.txt\"")
      item {:key "freeze" :title "snapshot" :vars {}}
      _ (ec.io.fs/write inc-path "included A")
      r (jobs/create-run! j item)
      d (:dir r)]
  (ec.io.fs/write inc-path "included B")
  (ec.io.fs/write (str dir "/review.tpl.ec.org") "replaced")
  (jobs/load-runs!)
  (jobs/start-run! (jobs/run (:id r)) (assoc j :body "new B"))
  (check! (starts-with? (ec.io.fs/read (str d "/prompt.md")) "original\nincluded A") "admission freezes prompt and includes")
  (check! (starts-with? (ec.io.fs/read (str d "/report.ec.org")) "#+title: PR") "template survives reload")
  (check! (= (:id r) (:id (jobs/create-run! j item))) "duplicate admission reuses run")
  (check! (= "RUNNING" (:state (jobs/run (:id r)))) "duplicate admission never erases facts"))

(let [before (ec.io.fs/read jobs-file)
      revision (:revision (jobs/job-command []))
      changed (jobs/job-command ["limit" "review-prs" "4" revision])]
  (check! (:ok changed) (str "edit limit " changed))
  (check! (= (String/replace before ":MAX_LIVE: 1" ":MAX_LIVE: 4") (ec.io.fs/read jobs-file)) "other bytes preserved")
  (check! (not (:ok (jobs/job-command ["pause" "review-prs" revision]))) "reject stale edit")
  (check! (:ok (jobs/job-command ["undo" "review-prs" (:revision changed)])) "undo edit")
  (check! (= before (ec.io.fs/read jobs-file)) "round trip exact")
  (check! (:ok (jobs/job-command ["redo" "review-prs" revision])) "redo edit")
  (check! (:ok (jobs/job-command ["undo" "review-prs" (:revision changed)])) "undo after redo")
  (let [paused (jobs/job-command ["pause" "review-prs" revision])]
    (check! (and (:ok paused) (not (:active? (jobs/job "review-prs")))) "pause")
    (check! (:ok (jobs/job-command ["enable" "review-prs" (:revision paused)])) "enable")))

(let [r (first (jobs/runs)) path (str (:dir r) "/facts.jsonl") original (ec.io.fs/read path)]
  (doseq [damage ["{" "broken\n" "{\"a\":\"state\",\"v\":\"QUEUED\",\"seq\":1}\n"]]
    (ec.io.fs/write path (str original damage))
    (jobs/load-runs!)
    (check! (= "BLOCKED" (:state (jobs/run (:id r)))) "invalid event cannot schedule")
    (check! (try (jobs/add-fact! r "note" "bad") false (catch _ true)) "damaged ledger is read-only"))
  (ec.io.fs/write path original)
  (jobs/load-runs!)
  (check! (= (:state r) (:state (jobs/run (:id r)))) "restore valid log"))

(println (str "jobs-engine: " @*passed* " passed, " @*failed* " failed"))
(when (> @*failed* 0) (ec.sys/exit 1))
