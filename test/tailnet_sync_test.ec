;; Bi-Directional Tailnet Loomux / Station Inbox Sync — Pure-Enchant Test Suite
;;
;; Run in the dev shell with test/run-tailnet.sh.

(ns stellar.test.tailnet-sync-suite
  (:require [stellar.test.mux-harness :as h]
            [stellar.core.tailnet-sync :as ts]))

(def *passed* (atom 0))
(def *failed* (atom 0))

(defn assert-claim! [cond? label]
  (if cond?
    (do (swap! *passed* + 1)
        (println (str "  [OK]   " label)))
    (do (swap! *failed* + 1)
        (println (str "  [FAIL] " label)))))

;; ── 1. Pure Unit Tests: Schema, Datoms, Diffs, SSE Parser, Client Store ──────

(defn run-unit-tests! []
  (println "\n── Unit Tests: stellar.core.tailnet-sync (EDN/Datom Protocol & Client Store) ──")
  (assert-claim! (not (some #(contains? #{:session/approve :session/reject} (:op %))
                            (ts/session-quick-actions {:blocked? true :approval {:options []}})))
                 "No guessed approval keys when an agent needs free-form input")
  (let [s1 (ts/build-snapshot
             {:tx 1 :ts 1000 :host "100.64.0.10" :user "othman" :session "main"
              :triage [{:pane-id "p1" :tab-id "t1" :tab-name "Ora-C" :harness "claude"
                        :state "blocked" :unread true :project "Ora-C"
                        :approval {:detail "Approve edit?" :options [{:label "Yes, allow" :keys "y\r" :style "approve"}
                                                                     {:label "No" :keys "n\r" :style "reject"}]}}
                       {:pane-id "p2" :tab-id "t2" :tab-name "private-notes" :harness "agy"
                        :state "frozen" :frozen? true :unread false :project "notes"}]
              :messages [{:id "m1" :thread "th-deploy" :sender "ahmed" :topic "ops/deploy"
                          :title "Rollout check" :body "Ready to ship?" :kind "task" :created "2026-12-10T14:00:00Z"}
                         {:id "m2" :thread "th-deploy" :sender "sara" :topic "ops/deploy"
                          :title "Rollout check" :body "Tests green!" :kind "task" :created "2026-12-10T14:05:00Z"}]})]
    (assert-claim! (= (:schema s1) :loom.tailnet.sync/v1) "Snapshot carries :loom.tailnet.sync/v1 schema")
    (assert-claim! (= (count (:sessions s1)) 2) "Snapshot projects both active sessions")
    (assert-claim! (= (count (:threads s1)) 1) "Snapshot groups 2 messages into 1 Station Inbox thread")

    (let [blocked-s (first (:sessions s1))
          frozen-s (second (:sessions s1))
          th (first (:threads s1))]
      (assert-claim! (and (= (:status blocked-s) :blocked) (= true (:blocked? blocked-s)) (= true (:unread? blocked-s)))
                     "Blocked session exposes :blocked status, :blocked? true, :unread? true")
      (assert-claim! (= (get-in (first (:quick-actions blocked-s)) [:label]) "Yes, allow")
                     "Blocked session surfaces parsed approval quick-actions")
      (assert-claim! (and (= (:status frozen-s) :frozen)
                          (some #(= (:op %) :session/thaw) (:quick-actions frozen-s)))
                     "Frozen session exposes :frozen status and :session/thaw quick-action")
      (assert-claim! (and (= (:message-count th) 2) (= (:sender th) "sara") (= true (:blocked? th)) (= true (:unread? th)))
                     "Thread aggregates message-count=2, latest sender, unread & blocked task state")
      (assert-claim! (and (some #(= (:op %) :thread/reply) (:quick-actions th))
                          (some #(= (:op %) :thread/claim) (:quick-actions th))
                          (some #(= (:op %) :thread/done) (:quick-actions th)))
                     "Thread exposes bi-directional quick-actions (reply, claim, done)"))

    ;; Lossless EDN round-trip + client store materialization
    (let [edn-str (ts/encode-edn s1)
          decoded (ts/decode-edn edn-str)
          st0 (ts/apply-snapshot (ts/empty-client-store) decoded)]
      (assert-claim! (= (:tx st0) 1) "EDN round-trip hydrates client store tx=1")
      (assert-claim! (= (count (ts/store-sessions st0)) 2) "Client store materializes 2 sessions from 5-tuple Datoms")
      (assert-claim! (= (count (ts/store-threads st0)) 1) "Client store materializes 1 thread from 5-tuple Datoms")

      ;; Incremental diff + SSE framing + split-chunk parsing + apply-sse-event
      (let [s2 (ts/build-snapshot
                 {:tx 2 :ts 2000 :host "100.64.0.10" :user "othman" :session "main"
                  :triage [{:pane-id "p1" :tab-id "t1" :tab-name "Ora-C" :harness "claude"
                            :state "working" :unread false :project "Ora-C"}]
                  :messages [{:id "m1" :thread "th-deploy" :sender "ahmed" :topic "ops/deploy"
                              :title "Rollout check" :body "Ready to ship?" :kind "task" :created "2026-12-10T14:00:00Z"}
                             {:id "m2" :thread "th-deploy" :sender "sara" :topic "ops/deploy"
                              :title "Rollout check" :body "Tests green!" :kind "task" :created "2026-12-10T14:05:00Z"}]
                  :inbox-opts {:read-ids #{"th-deploy"} :claimed-ids #{"th-deploy"}}})
            delta (ts/diff-snapshots s1 s2 2 2000)
            sse-frame (str (ts/format-sse-keepalive 2) (ts/format-sse-event :datoms 2 :edn delta))
            half (quot (count sse-frame) 2)
            p1 (ts/parse-sse-chunk (subs sse-frame 0 half))
            p2 (ts/parse-sse-chunk (str (:rest p1) (subs sse-frame half (count sse-frame))))
            st1 (reduce ts/apply-sse-event st0 (into (:events p1) (:events p2)))
            sess-after (ts/store-sessions st1)
            th-after (first (ts/store-threads st1))]
        (assert-claim! (and (:changed? delta) (> (count (:datoms delta)) 0))
                       "diff-snapshots emits incremental Datom retractions & assertions")
        (assert-claim! (= (count sess-after) 1)
                       "Retraction Datoms remove closed session p2 from client store")
        (assert-claim! (= (:session/status (first sess-after)) :working)
                       "Assertion Datoms update p1 status to :working via SSE frame")
        (assert-claim! (and (= false (:thread/unread? th-after)) (= true (:thread/claimed? th-after)))
                       "Assertion Datoms update thread unread?=false and claimed?=true via SSE frame")))

    ;; Grant scope isolation
    (let [scoped (ts/scope-snapshot s1 "Ora-C")]
      (assert-claim! (and (= (count (:sessions scoped)) 1)
                          (= (:title (first (:sessions scoped))) "Ora-C")
                          (= (count (:threads scoped)) 0))
                     "scope-snapshot isolates Ora-C session and hides unscoped sessions/inbox"))))

;; ── 2. End-to-End Live Daemon Integration: EDN Snapshot, Live SSE, Actions ───

(defn- read-sse-until-event [fd buf target-event timeout-ms]
  (let [deadline (+ (ec.lang.time/system-time :millisecond) timeout-ms)]
    (loop [acc buf]
      (let [parsed (ts/parse-sse-chunk acc)
            hit (first (filter #(= (:event %) target-event) (:events parsed)))]
        (if hit
          {:event hit :all-events (:events parsed) :rest (:rest parsed)}
          (let [rem (- deadline (ec.lang.time/system-time :millisecond))]
            (if (<= rem 0)
              {:event nil :all-events (:events parsed) :rest acc}
              (let [ev (ec.pty/poll [] [fd] (min 40 rem))]
                (if (> (count (:fds ev)) 0)
                  (let [ch (ec.unix/read fd 65536)]
                    (cond
                      (= ch :eof) {:event nil :all-events (:events parsed) :rest acc}
                      (some? ch) (recur (str acc ch))
                      :else (recur acc)))
                  (recur acc))))))))))

(defn- open-sse-client [host port path]
  (let [fd (ec.tcp/connect host port)
        req (str "GET " path " HTTP/1.1\r\nHost: " host ":" port "\r\nAccept: text/event-stream\r\n\r\n")]
    (ec.unix/write fd req)
    ;; Read HTTP response headers
    (let [deadline (+ (ec.lang.time/system-time :millisecond) 3000)]
      (loop [acc ""]
        (let [sep (index-of acc "\r\n\r\n")]
          (if (and (some? sep) (>= sep 0))
            {:fd fd :headers (subs acc 0 sep) :buf (subs acc (+ sep 4) (count acc))}
            (let [rem (- deadline (ec.lang.time/system-time :millisecond))]
              (if (<= rem 0)
                {:fd fd :headers acc :buf ""}
                (let [ev (ec.pty/poll [] [fd] (min 40 rem))]
                  (if (> (count (:fds ev)) 0)
                    (let [ch (ec.unix/read fd 65536)]
                      (if (and (some? ch) (not= ch :eof))
                        (recur (str acc ch))
                        {:fd fd :headers acc :buf ""}))
                    (recur acc)))))))))))

(defn run-live-daemon-integration! []
  (println "\n── End-to-End Integration: Live Daemon EDN/Datom Sync, SSE Stream & Frosted UI ──")
  (let [w (h/setup-env! {:env {"LOOM_MUX_PANE_SCOPES" "0" "LOOM_MUX_INBOX_MOCK" "1"}})]
    (try
      ;; 1. Spawn two tabs: Ora-C (agent session) and private-notes (for scope isolation)
      (h/unix-rpc! (:sock w) {:op "new-tab" :name "Ora-C" :cmd "/bin/sh" :args []})
      (h/unix-rpc! (:sock w) {:op "new-tab" :name "private-notes" :cmd "/bin/sh" :args []})
      (ec.runtime.process/sleep 250)

      ;; Trigger OSC 9 blocked state on Ora-C and inject a Station Inbox task thread + enable mock inbox send
      (h/unix-rpc! (:sock w) {:op "send-keys" :target "Ora-C" :text "printf '\\033]9;Approve deploy?\\007'" :enter true})
      (h/unix-rpc! (:sock w) {:op "eval" :code "(do (swap! *state* assoc-in [:work :messages] [{\"id\" \"msg-101\" \"thread\" \"th-101\" \"sender\" \"ahmed\" \"topic\" \"ops/release\" \"title\" \"Ship Loomux Sync\" \"kind\" \"task\" \"created\" \"2026-12-10T15:30:00Z\" \"body\" \"Please verify Tailnet EDN stream and reply here.\"}]) (swap! *state* update :tabs (fn [ts] (mapv (fn [t] (if (= (:name t) \"Ora-C\") (assoc t :unread true :project \"Ora-C\") t)) ts))) :ok)"})
      (ec.runtime.process/sleep 250)

      ;; 2. Fetch EDN snapshot using reusable tailnet-sync/fetch-snapshot client helper
      (let [snap (ts/fetch-snapshot "127.0.0.1" (:port w) {:format :edn :local? true})
            ora-s (first (filter #(= (:title %) "Ora-C") (:sessions snap)))
            th-101 (first (filter #(= (:id %) "th-101") (:threads snap)))]
        (assert-claim! (and (= true (:ok snap)) (= (:schema snap) :loom.tailnet.sync/v1) (= (:mode snap) :full))
                       "GET /api/tailnet/snapshot returns valid EDN :loom.tailnet.sync/v1 snapshot")
        (assert-claim! (and (some? ora-s) (= (:status ora-s) :blocked) (= true (:blocked? ora-s)) (= true (:unread? ora-s)))
                       "EDN snapshot exposes Ora-C session with :blocked status, :unread? true & quick-actions")
        (assert-claim! (and (some? th-101) (= (:title th-101) "Ship Loomux Sync") (= true (:unread? th-101)) (= true (:blocked? th-101)))
                       "EDN snapshot exposes Station Inbox thread th-101 with unread/blocked state")
        (assert-claim! (> (count (:datoms snap)) 10)
                       "EDN snapshot includes canonical 5-tuple Datoms [e a v tx added?]")

        ;; 3. Also verify JSON snapshot endpoint for browser UI compatibility
        (let [jsnap (h/http-get-json (:port w) "/api/tailnet/snapshot?format=json&local=1")]
          (assert-claim! (and (= true (get jsnap "ok")) (>= (count (or (get jsnap "sessions") [])) 2))
                         "GET /api/tailnet/snapshot?format=json returns browser-ready JSON"))

        ;; 4. Open live SSE EDN stream (/api/tailnet/stream?format=edn) and hydrate external client store!
        (let [sse (open-sse-client "127.0.0.1" (:port w) "/api/tailnet/stream?format=edn&local=1")
              sfd (:fd sse)]
          (try
            (assert-claim! (h/contains-str? (:headers sse) "text/event-stream")
                           "GET /api/tailnet/stream responds with Content-Type: text/event-stream")
            (let [init-ev (read-sse-until-event sfd (:buf sse) "snapshot" 2000)
                  cstore0 (if (:event init-ev)
                            (ts/apply-sse-event (ts/empty-client-store) (:event init-ev))
                            (ts/empty-client-store))]
              (assert-claim! (and (some? (:event init-ev)) (> (:tx cstore0) 0) (>= (count (ts/store-sessions cstore0)) 2))
                             "Live SSE stream immediately pushes EDN snapshot and hydrates external client store")

              ;; 5. Execute bi-directional EDN quick actions (session/approve, thread/claim, thread/mark-read)
              (let [r-app (ts/post-action "127.0.0.1" (:port w)
                                          {:op :session/approve :target (:id ora-s) :keys "echo TAILNET_APPROVED_OK\r"}
                                          {:format :edn})
                    r-clm (ts/post-action "127.0.0.1" (:port w)
                                          {:op :thread/claim :thread-id "th-101" :msg-id "msg-101"}
                                          {:format :edn})]
                (assert-claim! (and (= true (:ok r-app)) (= true (:ok r-clm)))
                               "POST /api/tailnet/action executes EDN :session/approve and :thread/claim")

                ;; 6. Verify live SSE pushes incremental `event: datoms` to external client store!
                (let [delta-ev (read-sse-until-event sfd (:rest init-ev) "datoms" 2500)
                      cstore1 (reduce ts/apply-sse-event cstore0 (:all-events delta-ev))
                      ;; Drain any second delta from the second action
                      delta-ev2 (read-sse-until-event sfd (:rest delta-ev) "datoms" 400)
                      cstore2 (reduce ts/apply-sse-event cstore1 (:all-events delta-ev2))
                      ora-after (first (filter #(= (:session/title %) "Ora-C") (ts/store-sessions cstore2)))
                      th-after (first (filter #(= (:thread/id %) "th-101") (ts/store-threads cstore2)))]
                  (assert-claim! (some? (:event delta-ev))
                                 "Live SSE stream pushes real-time incremental `event: datoms` on action")
                  (assert-claim! (and (some? ora-after) (= (:session/status ora-after) :working) (= false (:session/blocked? ora-after)))
                                 "External client Datom store reflects approved Ora-C session (:working, blocked?=false)")
                  ;; Explicitly test :session/mark-read + :thread/reply bi-directional round-trip
                  (let [r-mr (ts/post-action "127.0.0.1" (:port w) {:op :session/mark-read :target (:id ora-s)} {:format :edn})
                        r-rep (ts/post-action "127.0.0.1" (:port w)
                                              {:op :thread/reply :thread-id "th-101" :msg-id "msg-101"
                                               :topic "ops/release" :title "Ship Loomux Sync" :text "Verified over Tailnet EDN!"}
                                              {:format :edn})
                        d-ev3 (read-sse-until-event sfd (:rest delta-ev2) "datoms" 2000)
                        cstore3 (reduce ts/apply-sse-event cstore2 (:all-events d-ev3))
                        d-ev4 (read-sse-until-event sfd (:rest d-ev3) "datoms" 400)
                        cstore4 (reduce ts/apply-sse-event cstore3 (:all-events d-ev4))
                        ora-read (first (filter #(= (:session/title %) "Ora-C") (ts/store-sessions cstore4)))
                        th-rep (first (filter #(= (:thread/id %) "th-101") (ts/store-threads cstore4)))]
                    (assert-claim! (and (= true (:ok r-mr)) (= false (:session/unread? ora-read)))
                                   "Bi-directional :session/mark-read clears unread? via live SSE Datom stream")
                    (assert-claim! (and (= true (:ok r-rep)) (= 2 (:thread/message-count th-rep))
                                        (h/contains-str? (:thread/preview th-rep) "Verified over Tailnet EDN!"))
                                   "Bi-directional :thread/reply echoes reply and updates thread message-count=2 over SSE"))
                  (assert-claim! (and (some? th-after) (= true (:thread/claimed? th-after)) (= false (:thread/unread? th-after)))
                                 "External client Datom store reflects claimed & read Station Inbox thread th-101"))

                ;; 7. Verify PTY actually received the quick-action keys!
                (ec.runtime.process/sleep 200)
                (let [rp (h/unix-rpc! (:sock w) {:op "read-pane" :target (:id ora-s) :format "plain"})]
                  (assert-claim! (h/contains-str? (get rp "content") "TAILNET_APPROVED_OK")
                                 "Bi-directional :session/approve delivered keys to live PTY"))

                ;; 8. Verify since_tx incremental delta snapshot endpoint
                (let [d-snap (ts/fetch-snapshot "127.0.0.1" (:port w) {:format :edn :since-tx (:tx snap) :local? true})]
                  (assert-claim! (and (= true (:ok d-snap)) (= (:mode d-snap) :delta) (> (count (:datoms d-snap)) 0))
                                 "GET /api/tailnet/snapshot?since_tx=N returns incremental :delta Datoms"))

                ;; 9. Verify bi-directional :datom/transact from external client
                (let [tx-res (ts/post-action "127.0.0.1" (:port w)
                                             {:op :datom/transact :datoms [["thread/th-101" :thread/unread? true 99 true]]}
                                             {:format :edn})
                      snap2 (ts/fetch-snapshot "127.0.0.1" (:port w) {:format :edn :local? true})
                      th2 (first (filter #(= (:id %) "th-101") (:threads snap2)))]
                  (assert-claim! (and (= true (:ok tx-res)) (= 1 (:applied tx-res)) (= true (:unread? th2)))
                                 "POST /api/tailnet/action :datom/transact applies external Datom assertion bi-directionally"))))
            (finally
              (try (ec.unix/close sfd) (catch _ nil)))))

        ;; 10. Verify Tailnet grant scope isolation on /api/tailnet/snapshot
        (let [gr (h/unix-rpc! (:sock w) {:op "grant-create" :grantee "ahmed" :preset "view" :scope "Ora-C"})
              tok (get-in gr ["grant" "token"])
              scoped-snap (ts/fetch-snapshot "127.0.0.1" (:port w) {:format :edn :token tok :local? true})
              titles (set (map :title (:sessions scoped-snap)))]
          (assert-claim! (and (contains? titles "Ora-C") (not (contains? titles "private-notes")) (= 0 (count (:threads scoped-snap))))
                         "Grant token scope isolates /api/tailnet/snapshot to Ora-C and hides private-notes & inbox"))

        ;; 11. Verify Frosted-Glass Session & Thread Cards in Loomux Web UI HTML
        (let [html (h/http-req-raw "127.0.0.1" (:port w) "GET" "/" "")]
          (assert-claim! (and (h/contains-str? html "backdrop-filter:blur(18px)")
                              (h/contains-str? html "glass-card")
                              (h/contains-str? html "session-card")
                              (h/contains-str? html "thread-card")
                              (h/contains-str? html "syncPill")
                              (h/contains-str? html "/api/tailnet/stream")
                              (h/contains-str? html "/api/tailnet/action")
                              (h/contains-str? html "renderGlassSessionCard")
                              (h/contains-str? html "renderGlassThreadCard"))
                         "Loomux Web UI renders frosted-glass session & thread cards wired to live Tailnet SSE & actions")))
      (finally
        (try (h/teardown-env! w) (catch _ nil))))))

(defn -main [& _]
  (println "=== Bi-Directional Tailnet Loomux / Station Inbox Sync Test Suite ===")
  (run-unit-tests!)
  (run-live-daemon-integration!)
  (println (str "\nTotal: " @*passed* " passed, " @*failed* " failed."))
  (when (> @*failed* 0)
    (ec.sys/exit 1)))

(-main)
