;; Loomux session rescue — unit suite (no daemon, no PTY).
;;
;; Run with:
;;   test/run-rescue.sh
;; (it points XDG_STATE_HOME at a scratch folder for the file round-trips)

(ns stellar.test.rescue-suite
  (:require [stellar.core.rescue :as r]))

(def *passed* (atom 0))
(def *failed* (atom 0))

(defn check! [ok? label]
  (if ok?
    (swap! *passed* + 1)
    (do (swap! *failed* + 1)
        (println (str "  [FAIL] " label)))))

(def a1 "aaaaaaaa-0000-4000-8000-000000000001")
(def a2 "aaaaaaaa-0000-4000-8000-000000000002")
(def a3 "aaaaaaaa-0000-4000-8000-000000000003")

(defn parse-tests! []
  (check! (r/uuid? a1) "a uuid is a uuid")
  (check! (not (r/uuid? "resume")) "a word is not")
  (check! (not (r/uuid? nil)) "nil is not")
  (check! (= a1 (r/codex-resume-id ["/nix/store/x-codex/bin/codex" "--dangerously-bypass-approvals-and-sandbox" "resume" a1]))
          "codex resume id from argv")
  (check! (nil? (r/codex-resume-id ["codex" "resume"])) "codex resume without id")
  (check! (nil? (r/codex-resume-id ["codex" "resume" "--last"])) "codex resume --last is not an id")
  (check! (= a2 (r/claude-resume-id ["claude" "--resume" a2])) "claude --resume id")
  (check! (= a2 (r/claude-resume-id ["claude" "-r" a2])) "claude -r id")
  (check! (r/codex-argv? ["/nix/store/c23-codex-0.169.0/lib/codex/bin/codex" "resume"]) "codex binary path")
  (check! (r/codex-argv? ["node" "/usr/lib/node_modules/codex"]) "codex under node")
  (check! (not (r/codex-argv? ["bash" "-c" "codex"])) "a shell is not codex")
  (check! (r/claude-argv? ["/etc/profiles/per-user/u/bin/claude"]) "claude path")
  (check! (r/yolo? ["claude" "--dangerously-skip-permissions"]) "claude yolo flag")
  (check! (r/yolo? ["codex" "--dangerously-bypass-approvals-and-sandbox"]) "codex yolo flag")
  (check! (not (r/yolo? ["claude"])) "no yolo flag"))

(defn argv-tests! []
  (check! (= ["claude" ["--dangerously-skip-permissions" "--resume" a1]]
             (r/resume-argv {:harness "claude" :id a1 :yolo true}))
          "claude resume keeps yolo")
  (check! (= ["claude" ["--resume" a1]] (r/resume-argv {:harness "claude" :id a1 :yolo false}))
          "claude resume without yolo")
  (check! (= ["codex" ["--dangerously-bypass-approvals-and-sandbox" "resume" a2]]
             (r/resume-argv {:harness "codex" :id a2 :yolo true}))
          "codex resume keeps yolo"))

(defn loss-tests! []
  (let [old {:file "loom--1.json" :ts 1 :sessions [{:id a1} {:id a2}]}
        new {:file "loom--2.json" :ts 2 :sessions [{:id a2} {:id a3}]}
        clean {:file "loom--3.json" :ts 3 :sessions [{:id a1}]}]
    (check! (= [a3] (map :id (r/lost-sessions new #{a2}))) "lost = archived minus running")
    (check! (empty? (r/lost-sessions new #{a2 a3})) "nothing lost when all run")
    (check! (= "loom--2.json" (:file (:archive (r/pick-loss [new old] #{} #{}))))
            "newest loss wins")
    (check! (= "loom--1.json" (:file (:archive (r/pick-loss [new old] #{} #{"loom--2.json"}))))
            "a rescued loss is not offered again")
    (check! (= "loom--2.json" (:file (:archive (r/pick-loss [clean new old] #{a1} #{}))))
            "a lossless restart (all re-adopted) is skipped")
    (check! (nil? (r/pick-loss [clean] #{a1} #{})) "no loss, no plan")
    (check! (nil? (r/pick-loss [] #{} #{})) "no archives, no plan"))
  (check! (= (r/record-key [{:id a1 :name "x" :cwd "/"} {:id a2 :name "y" :cwd "/"}])
             (r/record-key [{:id a2 :name "y" :cwd "/"} {:id a1 :name "x" :cwd "/"}]))
          "record key ignores order")
  (check! (not= (r/record-key [{:id a1 :name "x" :cwd "/"}])
                (r/record-key [{:id a1 :name "renamed" :cwd "/"}]))
          "a rename is worth recording"))

(defn file-tests! []
  (let [dir (r/state-dir)
        cur (r/current-path "t")]
    (check! (not (starts-with? dir (str (ec.sys/env "HOME") "/.local"))) "suite runs on scratch state")
    (ec.io.fs/mkdir-p dir)
    ;; generation g1 recorded two sessions, then died
    (ec.io.fs/write cur (ec.data.codec.json/encode {:gen "g1" :ts 1000
                                      :sessions [{:harness "claude" :id a1 :cwd "/tmp" :name "one" :yolo true}
                                                 {:harness "codex" :id a2 :cwd "/tmp" :name "two" :yolo false}]}))
    (r/archive-previous! "t" "g2")
    (check! (not (ec.io.fs/exists? cur)) "boot moves the previous generation aside")
    (check! (= 1 (count (r/archives "t"))) "one archive")
    (let [p (r/plan "t" [])]
      (check! (= 2 (count (:lost p))) "both archived sessions are lost (none run)")
      (check! (= "two" (:name (second (sort-by :name (:lost p))))) "names survive the round trip")
      (check! (= false (:yolo (first (filter #(= "codex" (:harness %)) (:lost p))))) "flags survive")
      (r/mark-restored! "t" (:archive p))
      (check! (nil? (r/plan "t" [])) "after a rescue the same loss is not offered"))
    ;; the same generation booting again (handoff) keeps its record in place
    (ec.io.fs/write cur (ec.data.codec.json/encode {:gen "g3" :ts 2000 :sessions [{:id a3 :harness "claude"}]}))
    (r/archive-previous! "t" "g3")
    (check! (ec.io.fs/exists? cur) "same generation is not archived")
    ;; recording with no panes writes an empty record once
    (check! (= 0 (r/record! "t" "g3" [])) "record of no panes")
    (check! (= 0 (count (get (ec.data.codec.json/decode (str (ec.io.fs/read cur))) "sessions"))) "record written")))

(parse-tests!)
(argv-tests!)
(loss-tests!)
(file-tests!)
(println (str "rescue: " @*passed* " passed, " @*failed* " failed"))
(when (> @*failed* 0) (ec.sys/exit 1))
