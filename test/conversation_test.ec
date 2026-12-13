;; Loomux conversations — pure unit suite (no daemon, no PTY, no agents).
;;
;; Run with:
;;   test/run-conversation.sh

(ns stellar.test.conversation-suite
  (:require [stellar.core.conversation :as conv]
            [stellar.core.codex-watch :as cw]))

(def *passed* (atom 0))
(def *failed* (atom 0))

(defn check! [ok? label]
  (if ok?
    (swap! *passed* + 1)
    (do (swap! *failed* + 1)
        (println (str "  [FAIL] " label)))))

(def now 1800000000000)

(defn identity-tests! []
  (check! (= "-home-u-my-app-v2-x" (conv/claude-slug "/home/u/my_app.v2 x"))
          "Claude's folder name replaces every non-alphanumeric, not only / . _")
  (check! (= "-home-u-proj" (conv/claude-slug "/home/u/proj")) "a plain path keeps its letters")
  (check! (= {:harness "claude" :pid 12}
             (conv/agent-process [{:pid 10 :comm "zsh"} {:pid 12 :comm ".claude-unwrapp"} {:pid 13 :comm "codex"}]))
          "the first agent in the tree is the pane's agent (truncated Nix comm included)")
  (check! (= "codex" (:harness (conv/agent-process [{:pid 1 :comm "bash"} {:pid 2 :comm "codex"}]))) "codex is found")
  (check! (nil? (conv/agent-process [{:pid 1 :comm "bash"} {:pid 2 :comm "vim"}])) "a shell pane has no agent")
  (check! (= "abc" (conv/cmdline-session-id "claude\u0000--session-id\u0000abc\u0000--dangerously-skip-permissions"))
          "--session-id is read from a NUL-separated command line")
  (check! (= "xyz" (conv/cmdline-session-id "claude --session-id=xyz")) "--session-id=VALUE form")
  (check! (nil? (conv/cmdline-session-id "claude --resume abc")) "a resume without --session-id is not a binding")
  (let [u (conv/uuid-v4 "0123456789abcdef0123456789abcdef" 3)]
    (check! (= "01234567-89ab-4def-b123-456789abcdef" u) "v4 UUID layout with version and variant nibbles"))
  (check! (= 36 (count (conv/new-session-id))) "a fresh session id is a UUID")
  (check! (= #{"s1"} (conv/duplicate-sessions [["p1" "s1"] ["p2" "s1"] ["p3" "s2"] ["p4" nil] ["p5" nil]]))
          "a conversation open in two panes is flagged; unbound panes are not"))

(defn state-tests! []
  (let [r (fn [st at] {:state st :at at})]
    (check! (= {:state "blocked" :at 5} (conv/latest-report {:state "blocked" :state-at 5} {:state "working" :state-at 3}))
            "the newer report wins (hook)")
    (check! (= {:state "idle" :at 9} (conv/latest-report {:state "working" :state-at 5} {:state "idle" :state-at 9}))
            "the newer report wins (Claude registry, e.g. after an Esc interrupt)")
    (check! (nil? (conv/agent-state nil "working" "idle" now)) "no report keeps the screen heuristics")
    (check! (= "blocked" (conv/agent-state (r "working" now) "blocked" "working" now)) "a visible prompt blocks")
    (check! (= "blocked" (conv/agent-state (r "blocked" (- now 1000)) nil "working" now)) "a fresh permission request blocks")
    (check! (= "working" (conv/agent-state (r "blocked" (- now 60000)) nil "blocked" now))
            "once the prompt is gone the approved turn works again")
    (check! (= "working" (conv/agent-state (r "working" now) "ready" "idle" now)) "a submitted prompt is working, whatever the spinner")
    (check! (= "done" (conv/agent-state (r "done" now) "working" "working" now)) "Stop means done")
    (check! (= "done" (conv/agent-state (r "idle" now) nil "working" now)) "idle after work is done")
    (check! (= "idle" (conv/agent-state (r "idle" now) nil "idle" now)) "idle before any work stays idle"))
  (check! (= "working" (conv/codex-thread-state {"type" "active" "activeFlags" []})) "codex active")
  (check! (= "blocked" (conv/codex-thread-state {"type" "active" "activeFlags" ["waitingOnApproval"]})) "codex approval")
  (check! (= "blocked" (conv/codex-thread-state {"type" "active" "activeFlags" ["waitingOnUserInput"]})) "codex question")
  (check! (= "idle" (conv/codex-thread-state {"type" "idle"})) "codex idle")
  (check! (nil? (conv/codex-thread-state {"type" "notLoaded"})) "an unloaded thread says nothing"))

(defn codex-tests! []
  (let [state conv/codex-state]
    (check! (= "working" (state "working" "ready" "done" false)) "redraw cannot end an active turn")
    (check! (= "working" (state "working" "ready" "done" true)) "active report beats shortcuts")
    (check! (= "blocked" (state "blocked" "ready" "working" true)) "daemon approval never expires on a timer")
    (check! (= "working" (state nil nil "working" true)) "silence after disconnect is not completion")
    (check! (= "working" (state "idle" "working" "done" true)) "live activity beats stale idle")
    (check! (= "working" (state nil "ready" "working" false)) "partial redraw cannot end an unbound turn")
    (check! (= "done" (state nil "ready" "working" true)) "unbound turn can finish on a ready screen")
    (check! (= "done" (state "idle" nil "working" true)) "daemon idle finishes a turn")
    (check! (= "idle" (state "idle" "ready" "idle" true)) "startup is idle")
    (check! (= "error" (state "error" "ready" "working" true)) "daemon errors surface")))

(defn correlate-tests! []
  (check! (= (ec.sys/cwd) (conv/proc-cwd "self")) "read-link result yields the real process directory")
  (check! (nil? (conv/proc-cwd "missing-pid")) "read-link failure is not a directory")
  (check! (nil? (conv/correlate "t" nil now [{:id "x" :cwd nil :input-at now}])) "missing paths never match")
  (let [panes [{:id "a" :cwd "/w/app" :input-at (- now 300) :thread nil}
               {:id "b" :cwd "/w/other" :input-at (- now 200) :thread nil}
               {:id "c" :cwd "/w/app/" :input-at (- now 90000) :thread nil}]]
    (check! (= "a" (conv/correlate "t1" "/w/app" now panes)) "the pane in that folder that just sent Enter")
    (check! (nil? (conv/correlate "t1" "/w/elsewhere" now panes)) "no pane in the thread's folder -> unbound")
    (check! (nil? (conv/correlate "t1" "/w/app" now (assoc-in panes [2 :input-at] (- now 100))))
            "two panes in one folder pressing Enter together are ambiguous")
    (check! (= "c" (conv/correlate "t1" "/w/app" now (-> panes (assoc-in [2 :input-at] (- now 100)) (assoc-in [2 :thread] "t1"))))
            "ambiguity resolves to the pane already on that thread")
    (check! (nil? (conv/correlate "t1" "/w/app" now [{:id "x" :cwd "/w/app" :input-at nil}]))
            "a pane that typed nothing is never guessed")))

(defn ws-tests! []
  (let [f (cw/encode-frame 1 "{\"a\":1}")
        bs (ec.data.bytes/to-list f)]
    (check! (= [129 135 0 0 0 0] (vec (take 6 bs))) "client text frame: FIN+text, masked length, zero key")
    (check! (= 13 (ec.str/byte-size f)) "payload follows the header unchanged"))
  (let [big (apply str (repeat 300 "x"))
        f (cw/encode-frame 1 big)]
    (check! (= [129 254 1 44] (vec (take 4 (ec.data.bytes/to-list f)))) "16-bit extended length"))
  (let [server (fn [op payload] (ec.data.bytes/from-iolist [(+ 128 op) (ec.str/byte-size (ec.data.bytes/from-iolist [payload])) payload]))
        two (ec.data.bytes/from-iolist [(server 1 "{\"x\":1}") (server 1 "{\"y\":2}") [129 50 104]])
        r (cw/decode-frames two)]
    (check! (= ["{\"x\":1}" "{\"y\":2}"] (mapv #(str (:payload %)) (:frames r))) "two complete frames are split")
    (check! (= 3 (ec.str/byte-size (:rest r))) "a partial frame waits for more bytes")
    (let [long (apply str (repeat 200 "y"))
          fr (ec.data.bytes/from-iolist [129 126 0 200 long])]
      (check! (= long (str (:payload (first (:frames (cw/decode-frames fr)))))) "16-bit server length"))))

(defn model-tests! []
  (let [m0 {:threads {} :activations [] :wants []}
        started {"method" "thread/started" "params" {"thread" {"id" "t1" "cwd" "/w/app/" "path" "/rollout-t1.jsonl"}}}
        sub {"method" "thread/started" "params" {"thread" {"id" "t2" "cwd" "/w/app" "agentRole" "explorer"}}}
        active (fn [id] {"method" "thread/status/changed" "params" {"threadId" id "status" {"type" "active" "activeFlags" []}}})
        approval {"method" "thread/status/changed" "params" {"threadId" "t1" "status" {"type" "active" "activeFlags" ["waitingOnApproval"]}}}
        idle {"method" "thread/status/changed" "params" {"threadId" "t1" "status" {"type" "idle"}}}
        m (-> m0 (cw/apply-message started 1) (cw/apply-message sub 2) (cw/apply-message (active "t1") 3))]
    (check! (= "/rollout-t1.jsonl" (get-in m [:threads "t1" :transcript])) "keeps daemon rollout identity")
    (check! (= "/w/app" (get-in m [:threads "t1" :cwd])) "thread/started records the folder")
    (check! (= [{:thread "t1" :at 3}] (:activations m)) "a thread turning active is an activation")
    (check! (= "working" (get-in m [:threads "t1" :state])) "and is working")
    (let [m2 (-> m (cw/apply-message approval 4))]
      (check! (= "blocked" (get-in m2 [:threads "t1" :state])) "waiting on approval blocks")
      (check! (= 1 (count (:activations m2))) "approval inside a turn is not a new activation")
      (let [m3 (-> m2 (cw/apply-message idle 5) (cw/apply-message (active "t1") 6))]
        (check! (= 2 (count (:activations m3))) "the next turn is a new activation")))
    (check! (empty? (:activations (cw/apply-message (cw/apply-message m0 sub 1) (active "t2") 2)))
            "sub-agent threads never claim a pane")
    (let [m4 (cw/apply-message m0 (active "t9") 1)]
      (check! (= ["t9"] (:wants m4)) "an unknown thread's folder is asked for")
      (check! (= "/w/z" (get-in (cw/apply-message m4 {"id" 12 "result" {"thread" {"id" "t9" "cwd" "/w/z"}}} 2)
                                [:threads "t9" :cwd]))
              "the thread/read answer fills it in"))))

(let [event (fn [kind msg] (ec.data.codec.json/encode {:type "event_msg" :payload {:type kind :message msg}}))
      raw (join "\n" ["partial" (event "user_message" "hello")
                        (event "agent_reasoning" "hidden")
                        (ec.data.codec.json/encode {:type "response_item" :payload {:type "agent_message" :message "duplicate"}})
                        (event "agent_message" "✓ done") "{"])
      blocks (cw/rollout-blocks raw)]
  (check! (= 2 (count blocks)) "skip private, duplicate and incomplete records")
  (check! (= "hello" (:text (first blocks))) "user turn")
  (check! (= "✓ done" (:markdown (last blocks))) "assistant turn")
  (check! (nil? (cw/transcript-blocks "other" "/rollout-t1.jsonl")) "reject mismatched session"))


(let [completed (fn [kind parts]
                  (ec.data.codec.json/encode {:type "event_msg"
                                   :payload {:type "item_completed"
                                             :item {:type kind :content parts}}}))
      raw (join "\n" [(completed "UserMessage" [{:type "text" :text "calendar"}])
                       (completed "Reasoning" [{:type "Text" :text "hidden"}])
                       (completed "AgentMessage" [{:type "Text" :text "first"}
                                                  {:type "Image" :text "hidden"}
                                                  {:type "Text" :text "second"}])])
      blocks (cw/rollout-blocks raw)]
  (check! (= 2 (count blocks)) "only public completed messages")
  (check! (= "calendar" (:text (first blocks))) "completed user message")
  (check! (= "first\nsecond" (:markdown (last blocks))) "completed assistant text parts"))


(identity-tests!)
(state-tests!)
(codex-tests!)
(correlate-tests!)
(ws-tests!)
(model-tests!)
(println (str "conversation suite: " @*passed* " passed, " @*failed* " failed"))
(when (> @*failed* 0) (ec.sys/exit 1))
