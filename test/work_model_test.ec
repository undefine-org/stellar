;; Loomux Work model — pure unit suite (no daemon, no PTY, no terminal).
;;
;; Run with:
;;   test/run-work-model.sh

(ns stellar.test.work-model-suite
  (:require [stellar.core.work-model :as wm]))

(def *passed* (atom 0))
(def *failed* (atom 0))

(defn check! [ok? label]
  (if ok?
    (swap! *passed* + 1)
    (do (swap! *failed* + 1)
        (println (str "  [FAIL] " label)))))

(def now 1800000000000)
(def hour 3600000)
(def day 86400000)

(defn frecency-tests! []
  (check! (> (wm/frecency-score [(- now hour)] now) (wm/frecency-score [(- now (* 20 day))] now))
          "a recent visit outweighs an old one")
  (check! (> (wm/frecency-score [(- now (* 2 day)) (- now (* 3 day))] now)
             (wm/frecency-score [(- now (* 2 day))] now))
          "repeated visits add up")
  (let [m (reduce (fn [m i] (wm/record-visit m "/p" i)) {} (range 40))]
    (check! (= wm/visit-cap (count (get m "/p"))) "visits are capped")
    (check! (= 39 (last (get m "/p"))) "the newest visit is kept"))
  (check! (= {} (wm/record-visit {} "" now)) "blank keys are ignored")
  (let [projs [{:name "alpha" :path "/a"} {:name "beta" :path "/b"} {:name "gamma" :path "/g" :touched-ms (- now hour)}
               {:name "delta" :path "/d"}]
        visits {"/b" [(- now hour) (- now (* 2 hour))] "/d" [(- now (* 60 day))]}
        ranked (mapv :name (wm/rank-projects projs visits #{"/a"} now))]
    (check! (= ["beta" "alpha" "gamma" "delta"] ranked)
            (str "projects rank by frecency, then open sessions, then recent checkouts: " ranked)))
  (let [acts (wm/activity-visits [["/deep/x" (- now hour)] ["/deep/x" (- now day)] ["" now] ["/y" nil]])]
    (check! (= {"/deep/x" [(- now day) (- now hour)]} acts) (str "agent sessions become visits: " acts))
    (check! (= [1 2 3] (get (wm/merge-visits {"/a" [1 3]} {"/a" [2]}) "/a")) "visit maps merge in time order")
    (check! (= wm/visit-cap (count (get (wm/merge-visits {"/a" (vec (range 20))} {"/a" (vec (range 20 40))}) "/a")))
            "merged visits are capped")
    (let [old (- now (* 90 day))
          stale {:name "stale" :path "/s" :touched-ms old}]
      (check! (wm/dormant? stale {} #{} now) "untouched, unvisited checkouts are dormant")
      (check! (not (wm/dormant? stale acts #{"/s"} now)) "an open session wakes a project")
      (check! (not (wm/dormant? stale {"/s" [(- now day)]} #{} now)) "a recent session wakes a project")
      (check! (not (wm/dormant? (assoc stale :touched-ms (- now day)) {} #{} now)) "a fresh commit wakes a project")
      (check! (not (wm/dormant? (assoc stale :custom? true) {} #{} now)) "pinned projects never sleep"))))

(def items
  [{:tab-name "a1" :project "sample-hub" :state "working" :last-activity 10 :created-seq 2}
   {:tab-name "a2" :project "sample-hub" :state "idle" :last-activity 30 :created-seq 5}
   {:tab-name "b1" :project "enchant" :state "blocked" :last-activity 5 :created-seq 3}
   {:tab-name "b2" :project "enchant" :state "idle" :bucket "parked" :last-activity 50 :created-seq 4}
   {:tab-name "c1" :project "" :state "idle" :last-activity 1 :created-seq 1}
   {:tab-name "z" :project "x" :state "working" :bucket "archived" :created-seq 9}])

(defn triage-tests! []
  (let [by-proj (wm/triage-layout items :project)
        names (mapv :tab-name (:items by-proj))
        labels (mapv :label (:groups by-proj))]
    (check! (= ["a2" "a1" "b1" "b2" "c1"] names)
            (str "project mode default: project with the newest session first, newest session first, parked last: " names))
    (check! (= "enchant  ⚡1 ⏸1" (second labels)) (str "project header carries status counts: " labels))
    (check! (= 1 (:parked-count by-proj)) "parked count excludes archived")
    (check! (= [0 2 4] (mapv :start (:groups by-proj))) "group starts index the item vector"))
  (let [flip (fn [xs] (mapv #(assoc % :state (if (= (:state %) "working") "idle" "working")) xs))
        names (fn [xs] (mapv :tab-name (:items (wm/triage-layout xs :project))))]
    (check! (= (names items) (names (flip items))) "default order: status changes never reorder the project rail")
    (check! (= (names items) (names (mapv #(assoc % :last-activity 999) items))) "default order: activity never reorders")
    (check! (= ["c2" "c1"] (take 2 (names (conj items {:tab-name "c2" :project "" :state "idle" :created-seq 10}))))
            "opening a session moves its project to the top"))
  (let [urg (mapv :tab-name (:items (wm/triage-layout items :project {:projects :urgency :sessions :urgency})))]
    (check! (= ["b1" "b2" "a1" "a2" "c1"] urg) (str "urgency order: needs-you project first: " urg)))
  (let [mixed (mapv :tab-name (:items (wm/triage-layout items :project {:projects :name :sessions :opened})))]
    (check! (= ["c1" "b1" "b2" "a1" "a2"] mixed) (str "name + opened orders: " mixed)))
  (let [custom (mapv :tab-name (:items (wm/triage-layout items :project {:projects (fn [xs] (- (count xs)))
                                                                         :sessions (fn [it] (:tab-name it))})))]
    (check! (= "a1" (first custom)) (str "orders can be functions: " custom)))
  (check! (= (mapv :tab-name (:items (wm/triage-layout items :project)))
             (mapv :tab-name (:items (wm/triage-layout items :project {:projects :bogus}))))
          "unknown order names fall back to the default")
  (check! (and (wm/valid-triage-order? {:projects :urgency})
               (wm/valid-triage-order? {:sessions (fn [it] 0)})
               (not (wm/valid-triage-order? {:projects :bogus}))
               (not (wm/valid-triage-order? {:colour :red})))
          "valid-triage-order? checks names and keys")
  (let [notif {:tab-name "inv" :project "@ahmed" :state "blocked" :notif? true}]
    (check! (= "inv" (:tab-name (first (:items (wm/triage-layout (conj items notif) :project)))))
            "requests from people stay on top"))
  (let [by-st (wm/triage-layout items :status)]
    (check! (= ["b1" "a1" "a2" "c1"] (mapv :tab-name (:items by-st))) "status mode hides parked")
    (check! (= [:needs-you :running :idle] (mapv :key (:groups by-st))) "status groups in urgency order")
    (check! (= "IDLE (2)" (:label (last (:groups by-st)))) "status header counts")
    (let [busy (assoc-in items [1 :last-activity] 999)]
      (check! (= (mapv :tab-name (:items by-st)) (mapv :tab-name (:items (wm/triage-layout busy :status))))
              "activity alone never reorders the rail")))
  (let [pk (wm/triage-layout items :parked)]
    (check! (= ["b2"] (mapv :tab-name (:items pk))) "parked mode shows only parked")
    (check! (= :parked (:group (first (:items pk)))) "items carry their group"))
  (check! (= [] (:items (wm/triage-layout [] :project))) "empty rail")
  (let [only-idle (wm/triage-layout [{:tab-name "i" :state "idle"}] :status)]
    (check! (= [:idle] (mapv :key (:groups only-idle))) "statuses without sessions get no header")
    (check! (= ["i"] (mapv :tab-name (:items only-idle))) "and no phantom rows")))

(def msgs
  [{"id" "m1" "thread" "t1" "sender" "amine" "topic" "enchant/loom" "title" "Fix the rail" "created" "2026-12-10T10:00:00Z" "body" "first"}
   {"id" "m2" "thread" "t1" "sender" "example" "topic" "enchant/loom" "title" "Re: Fix the rail" "created" "2026-12-10T11:00:00Z" "body" "second"}
   {"id" "m3" "thread" "m3" "sender" "ahmed" "topic" "general" "title" "Lunch" "created" "2026-12-09T09:00:00Z" "body" "hi"}])

(def projects [{:name "enchant" :path "/p/enchant"} {:name "enchant-rsi" :path "/p/rsi"} {:name "sample-hub" :path "/c/sample-hub"}])

(defn inbox-tests! []
  (let [ths (wm/inbox-threads msgs {:read-ids #{"m3"}} {"t1" {"project" "enchant" "by" "copilot" "prompt" "Fix it"}}
                              [{:station-thread "t1" :tab-name "claude·enchant"}] {:me "example"})
        t1 (first (filter #(= "t1" (:id %)) ths))]
    (check! (= 2 (count ths)) "messages collapse into threads")
    (check! (= 2 (:message-count t1)) "thread counts its messages")
    (check! (= "enchant" (:project t1)) "assignment is attached")
    (check! (= 1 (count (:sessions t1))) "linked sessions are attached")
    (check! (starts-with? (wm/thread-row-text t1 (wm/time-ms "2026-12-10T12:00:00Z")) "▶ AM Fix the rail  1h")
            (str "row shows session, counterpart and age: " (wm/thread-row-text t1 (wm/time-ms "2026-12-10T12:00:00Z"))))
    (check! (String/contains? (wm/session-prompt t1) "Fix it") "session prompt carries the draft")
    (check! (String/contains? (wm/session-prompt t1) "work_inbox") "session prompt points at the thread"))
  (check! (= ["m1" "m2"] (mapv #(get % "id") (wm/thread-messages msgs "t1"))) "thread messages oldest first")
  (check! (= "enchant" (:name (wm/match-project projects "Enchant"))) "exact match is case-insensitive")
  (check! (= "enchant-rsi" (:name (wm/match-project projects "the enchant-rsi repo"))) "longest contained name wins")
  (check! (nil? (wm/match-project projects "")) "blank never matches")
  (let [a (wm/assignment-from-copilot {"project" "sample-hub" "brief" "b" "draft_prompt" "d"} projects)]
    (check! (= ["sample-hub" "/c/sample-hub" "d" "copilot"] [(get a "project") (get a "path") (get a "prompt") (get a "by")])
            "copilot reply resolves to a known project"))
  (check! (= "" (get (wm/assignment-from-copilot {"project" "nowhere"} projects) "project"))
          "unknown copilot project stays unassigned"))

;; Inbox board: whose move, lanes, proposals, ⚡ and snooze.
(def t0 (wm/time-ms "2026-12-10T12:00:00Z"))
(defn msg [id th sender created body & [extra]]
  (merge {"id" id "thread" th "sender" sender "topic" "general" "title" (str "T " th)
          "created" (str created) "body" body "recipients" ["example"]} extra))

(defn board-tests! []
  (check! (= 1797019363650 (wm/time-ms "1797019363650")) "epoch-ms strings parse")
  (check! (= 1797019363650 (wm/time-ms 1797019363650)) "numbers pass through")
  (check! (= 0 (wm/time-ms "1970-01-01T00:00:00Z")) "ISO epoch is zero")
  (check! (= 1796947200000 (wm/time-ms "2026-12-11T00:00:00Z")) (str "ISO dates parse: " (wm/time-ms "2026-12-11T00:00:00Z")))
  (check! (= ["2h" "3d" "5w" ""] [(wm/age-short (- t0 (* 2 hour)) t0) (wm/age-short (- t0 (* 3 day)) t0)
                                  (wm/age-short (- t0 (* 35 day)) t0) (wm/age-short 0 t0)]) "ages are compact")
  (let [agent-o {"kind" "agent" "harness" "claude"}
        ms [(msg "a1" "a" "amine" (- t0 hour) "can you review this?")
            (msg "b1" "b" "example" (- t0 (* 2 hour)) "ping" {"recipients" ["ahmed"]})
            (msg "c1" "c" "example" (- t0 (* 3 hour)) "U8 seed table passes" {"origin" agent-o})
            (msg "d1" "d" "ahmed" (- t0 (* 9 day)) "old news?")
            (msg "e1" "e" "ayman" (- t0 (* 4 hour)) "FYI deployed")
            (msg "f1" "f" "amine" (- t0 (* 5 hour)) "please look")
            (msg "g1" "g" "ahmed" (- t0 (* 6 hour)) "done here")
            (msg "h1" "h" "ahmed" (- t0 (* 30 60000)) "task" {"kind" "task"})
            (msg "i1" "i" "example" (- t0 (* 40 60000)) "Can you share?" {"origin" agent-o "recipients" ["ahmed" "example"]})]
        assign {"f" {"project" "enchant" "prompt" "Fix it" "ask" "Wants the rail fixed" "action" "agent" "by" "copilot"}
                "e" {"ask" "Deployed beta" "action" "fyi" "by" "copilot"}}
        ths (wm/inbox-threads ms {} assign [] {:me "example" :handled-ids #{"g"} :snoozed {"h" (+ t0 hour)}})
        by-id (into {} (map (fn [t] [(:id t) t]) ths))
        board (wm/inbox-board ths t0 false)
        lane-of (fn [id] (:lane (first (filter #(= id (:id %)) (:items (wm/inbox-board ths t0 true))))))]
    (check! (= "claude" (:who (get by-id "c"))) "an agent writing as me is the agent")
    (check! (= "CL" (wm/initials (:who (get by-id "c")))) "agents get initials too")
    (check! (= "ahmed" (:who (get by-id "b"))) "my own thread shows who I wrote to")
    (check! (= :waiting (lane-of "i")) "an agent writing to others speaks for me")
    (check! (= "ahmed" (:who (get by-id "i"))) "and the thread shows who it wrote to")
    (check! (= [:your-move :waiting :your-move :quiet :your-move :your-move :done :snoozed]
               (mapv lane-of ["a" "b" "c" "d" "e" "f" "g" "h"]))
            (str "lanes follow whose move it is: " (mapv lane-of ["a" "b" "c" "d" "e" "f" "g" "h"])))
    (check! (= [:your-move :waiting] (mapv :key (:groups board))) "open lanes only, in order")
    (check! (= {:snoozed 1 :quiet 1 :done 1} (:folded board)) "quiet, snoozed and handled fold")
    (check! (= "1 snoozed · 1 quiet · 1 handled" (wm/fold-text (:folded board))) "fold line counts them")
    (check! (= ["a" "f"] (vec (take 2 (map :id (:items board)))))
            (str "asks come first, newest first: " (mapv :id (:items board))))
    (check! (not (:ask? (first (filter #(= "e" (:id %)) (:items board))))) "copilot fyi is no ask")
    (check! (not (:ask? (first (filter #(= "c" (:id %)) (:items board))))) "a report without a question is no ask")
    (let [f (first (filter #(= "f" (:id %)) (:items board)))]
      (check! (= "✦ run agent → enchant" (:chip (wm/proposal f))) "proposal chip names action and project")
      (check! (= "✦ run agent → enchant · Wants the rail fixed" (wm/thread-subline f)) "subline shows the proposal")
      (check! (= "⚡" (wm/thread-mark f)) "an agent proposal is an ask"))
    (check! (= "you: ping" (wm/thread-subline (get by-id "b"))) "subline falls back to the latest message")
    (check! (= "agent" (:action (wm/proposal {:draft-prompt "x"}))) "old assignments read as agent runs")
    (check! (nil? (wm/proposal {})) "no proposal before the copilot read it")
    (check! (= "◉" (wm/thread-mark {:sessions [{:state "working"}]})) "a working session pulses")
    (check! (= (+ t0 day) (wm/snooze-until t0 "t")) "snooze until tomorrow")
    (check! (nil? (wm/snooze-until t0 "q")) "unknown snooze key"))
  (let [a (wm/assignment-from-copilot {"action" "Reply" "reply" "Yes, Friday." "ask" "Review?"} projects)]
    (check! (= ["reply" "Yes, Friday." "Review?"] [(get a "action") (get a "reply") (get a "ask")]) "copilot proposal fields are kept"))
  (check! (= "" (get (wm/assignment-from-copilot {"action" "dance"} projects) "action")) "unknown actions are dropped"))

(defn key-tests! []
  (check! (= "hello" (wm/decode-keys "hello")) "plain text passes through")
  (check! (= "\u001b" (wm/decode-keys "\u001b[27u")) "Esc")
  (check! (= wm/shift-esc (wm/decode-keys "\u001b[27;2u")) "Shift+Esc stays distinct")
  (check! (wm/shift-esc? (wm/decode-keys "\u001b[27;2u")) "Shift+Esc is recognised")
  (check! (wm/shift-esc? "\u001b[27;2;27~") "modifyOtherKeys Shift+Esc is recognised")
  (check! (= "\u001bz" (wm/decode-keys "\u001b[122;3u")) "Alt+z")
  (check! (= "\u0003" (wm/decode-keys "\u001b[99;5u")) "Ctrl+c")
  (check! (= "\u001bb" (wm/decode-keys "\u001b[98;3:1u")) "event-type suffix is ignored")
  (check! (= "\u001bz" (wm/decode-keys "\u001b[122;67u")) "caps lock bit is ignored")
  (check! (= "\u001b[Z" (wm/decode-keys "\u001b[9;2u")) "Shift+Tab")
  (check! (= "a\u001b[Ab" (wm/decode-keys "a\u001b[Ab")) "legacy arrows pass through")
  (check! (= "\u001b[C" (wm/decode-keys "\u001b[1;129C")) "Num Lock bit on an arrow is dropped")
  (check! (= "\u001b[A\u001b[B" (wm/decode-keys "\u001b[1;129A\u001b[1;65B")) "lock bits dropped on coalesced arrows")
  (check! (= "\u001b[1;5C" (wm/decode-keys "\u001b[1;133C")) "Ctrl+→ keeps Ctrl, drops Num Lock")
  (check! (= "\u001b[1;3D" (wm/decode-keys "\u001b[1;3D")) "Alt+← passes through")
  (check! (= "\u001b[1;5C" (wm/decode-keys "\u001b[1;5:1C")) "event-type suffix on arrows is ignored")
  (check! (= "\u001b[3~" (wm/decode-keys "\u001b[3;129~")) "Delete with Num Lock")
  (check! (= "\u001bOP" (wm/decode-keys "\u001b[1;129P")) "F1 with Num Lock")
  (check! (= "\u001b[H" (wm/decode-keys "\u001b[1;129H")) "Home with Num Lock")
  (check! (= "\u001b" (wm/decode-keys "\u001b[27;129u")) "Esc with Num Lock")
  (check! (= "\u001b[Z" (wm/decode-keys "\u001b[9;130u")) "Shift+Tab with Num Lock")
  (check! (= "\u001b[2;10r" (wm/decode-keys "\u001b[2;10r")) "other CSI sequences pass through")
  (check! (= "\u001b[<0;10;5M" (wm/decode-keys "\u001b[<0;10;5M")) "mouse reports pass through")
  (check! (= "\u001b[57441u" (wm/decode-keys "\u001b[57441u")) "unknown functional keys pass through"))

(defn jump-tests! []
  (let [hs (wm/jump-hints ["claude·workstation" "codex·beam" "shell"])]
    (check! (= ["c" "b" "s"] (mapv :key hs)) "first letters, then a word initial when the first is taken")
    (check! (= [[0] [6] [0]] (mapv :ats hs)) "each key points at its letter in the label"))
  (let [hs (wm/jump-hints ["aaa" "aab" "ab"])]
    (check! (= ["a" "b" "x"] (mapv :key (map #(update % :key (fn [k] (if (contains? #{"a" "b"} k) k "x"))) hs)))
            "letters inside the label before free letters")
    (check! (= 3 (count (distinct (map :key hs)))) "keys are distinct"))
  (let [hs (wm/jump-hints ["🤝 grant" "123"])]
    (check! (= "g" (:key (first hs))) "leading symbols are skipped")
    (check! (nil? (first (:ats (second hs)))) "a label without letters gets a badge key"))
  (let [labels (mapv #(str "session " %) (range 40))
        hs (wm/jump-hints labels)
        ks (mapv :key hs)]
    (check! (every? some? hs) "40 rows all get keys")
    (check! (= 40 (count (distinct ks))) "40 keys are distinct")
    (check! (not-any? (fn [a] (some (fn [b] (and (not= a b) (starts-with? b a))) ks)) ks)
            "keys are prefix-free")
    (check! (= {:hit 7} (wm/jump-step hs (nth ks 7))) "typing a whole key hits its row")
    (check! (some? (:narrow (wm/jump-step hs (subs (nth ks 7) 0 1)))) "a first letter narrows"))
  (let [hs (wm/jump-hints ["alpha" "beta"])]
    (check! (= {:hit 1} (wm/jump-step hs "B")) "keys match case-insensitively")
    (check! (:miss (wm/jump-step hs "q")) "an unknown letter misses")))

(frecency-tests!)
(let [items [{:state "working"} {:state "stuck"} {:state "blocked" :bucket "parked"} {:state "working" :bucket "archived"}]]
  (check! (= {:blocked 1 :working 1 :text "⚡1 blocked · ◉1 active"} (wm/rail-summary items)) "shared active counts")
  (check! (= {:status "parked" :state "parked" :glyph "⏸"} (wm/rail-row (nth items 2))) "parked across surfaces"))
(jump-tests!)
(triage-tests!)
(inbox-tests!)
(board-tests!)
(key-tests!)
(println (str "work-model: " @*passed* " passed, " @*failed* " failed"))
(when (> @*failed* 0) (ec.sys/exit 1))
