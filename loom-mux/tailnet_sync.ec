;; Bi-Directional Tailnet Loomux / Station Inbox Sync (EDN / Datom)
;;
;; Reusable, zero-coupling Enchant-native protocol & Datom projection engine:
;;   - Canonical 5-tuple Datoms: [e a v tx added?]
;;   - Active workstation agent sessions: status, title, harness, unread/blocked, quick-actions
;;   - Station Inbox threads: grouped messages, unread/blocked/claimed/archived, quick-actions
;;   - Snapshot + incremental Datom diff engine + SSE wire framing
;;   - Pure-Enchant client store materializer & Tailnet HTTP client helpers
;;     (directly reusable by external Enchant clients without coupling to any launcher)

(ns stellar.core.tailnet-sync)

(def schema-version :loom.tailnet.sync/v1)

;; ── Small Pure Helpers ───────────────────────────────────────────────────────

(defn- str-or [v fallback]
  (let [s (str (or v ""))]
    (if (> (count s) 0) s fallback)))

(defn- get-any [m & ks]
  (loop [rem ks]
    (if (empty? rem)
      nil
      (let [k (first rem)
            v (get m k)]
        (if (some? v) v (recur (rest rem)))))))

(defn- clean-snippet [s max-len]
  (let [raw (str (or s ""))
        flat (join " " (filter #(> (count %) 0)
                               (map trim (String/split (String/replace raw "\r" "") "\n"))))]
    (if (> (count flat) max-len)
      (str (subs flat 0 (- max-len 1)) "…")
      flat)))

(defn- sanitize-sse-line [s]
  ;; SSE data: lines must not contain literal unescaped newlines
  (-> (str (or s ""))
      (String/replace "\r" "\\r")
      (String/replace "\n" "\\n")))

;; ── EDN & JSON Codec ─────────────────────────────────────────────────────────

(defn encode-edn [x]
  (pr-str x))

(defn decode-edn [s]
  (let [t (trim (str (or s "")))]
    (when (> (count t) 0)
      (read-string t))))

(defn encode-payload [fmt data]
  (if (= (keyword (or fmt :edn)) :json)
    (ec.data.codec.json/encode data)
    (encode-edn data)))

(defn content-type-for [fmt]
  (if (= (keyword (or fmt :edn)) :json)
    "application/json; charset=utf-8"
    "application/edn; charset=utf-8"))

(defn decode-payload [body ctype]
  (let [t (trim (str (or body "")))
        ct (String/downcase (str (or ctype "")))]
    (cond
      (= (count t) 0) {}
      (or (and (some? (index-of ct "edn")) (>= (index-of ct "edn") 0))
          (and (starts-with? t "{") (some? (index-of t ":"))
               (not (starts-with? (trim (subs t 1 (count t))) "\""))))
      (let [parsed (try (decode-edn t) (catch _ nil))]
        (if (map? parsed) parsed (try (ec.data.codec.json/decode t) (catch _ {}))))
      :else
      (let [parsed (try (ec.data.codec.json/decode t) (catch _ nil))]
        (if (map? parsed) parsed (try (decode-edn t) (catch _ {})))))))

;; ── Agent Session Projection & Quick Actions ─────────────────────────────────

(defn normalize-session-status [raw-state frozen?]
  (let [s (String/downcase (str (or raw-state "idle")))]
    (cond
      frozen? :frozen
      (= s "blocked") :blocked
      (= s "stuck") :stuck
      (= s "working") :working
      (= s "done") :done
      (= s "frozen") :frozen
      :else :idle)))

(defn session-quick-actions [sess]
  (let [st (:status sess)
        blocked? (:blocked? sess)
        frozen? (:frozen? sess)
        unread? (:unread? sess)
        approval (:approval sess)
        parsed-opts (when (map? approval)
                      (or (:options approval) (get approval "options")))]
    (cond-> []
      ;; Without parsed choices, leave Open available for review.
      (and blocked? (vector? parsed-opts) (> (count parsed-opts) 0))
      (into (mapv (fn [opt]
                    (let [lbl (str-or (get-any opt :label "label") "Send")
                          ks (str (or (get-any opt :keys "keys") "y\r"))
                          sty (keyword (str-or (get-any opt :style "style") "ghost"))
                          op (if (= sty :reject) :session/reject :session/approve)]
                      {:id (str "opt-" (String/downcase (String/replace lbl " " "-")))
                       :label lbl
                       :op op
                       :style sty
                       :keys ks}))
                  (take 3 parsed-opts)))

      frozen?
      (conj {:id "thaw" :label "Thaw" :op :session/thaw :style :accent})

      (= st :working)
      (conj {:id "interrupt" :label "Stop" :op :session/interrupt :style :danger})

      unread?
      (conj {:id "mark-read" :label "Mark Read" :op :session/mark-read :style :ghost})

      true
      (conj {:id "focus" :label "Open" :op :session/focus :style :accent})

      (not= (:bucket sess) "parked")
      (conj {:id "park" :label "Park" :op :session/park :style :ghost})

      (= (:bucket sess) "parked")
      (conj {:id "unpark" :label "Resume" :op :session/unpark :style :ghost}))))

(defn project-session
  "Normalize a raw Loomux triage/pane map (keyword or string keys) into a canonical Tailnet session entity."
  [item]
  (let [pane-id (str-or (get-any item :pane-id :pane_id "pane_id" :id "id") "")
        tab-id (str-or (get-any item :tab-id :tab_id "tab_id") pane-id)
        host (str-or (get-any item :host "host") "local")
        eid (if (= host "local")
              (str "session/" pane-id)
              (str "session/" host "/" pane-id))
        frozen? (boolean (or (get-any item :frozen? :frozen "frozen")
                             (= (str (get-any item :state "state")) "frozen")))
        status (normalize-session-status (get-any item :state :status "state" "status") frozen?)
        blocked? (or (= status :blocked) (= status :stuck))
        unread? (boolean (or (get-any item :unread? :unread "unread") blocked?))
        title (str-or (get-any item :tab-name :tab_name :title "tab_name" "title") pane-id)
        harness (str-or (get-any item :harness "harness") "shell")
        project (str (or (get-any item :project "project") ""))
        cwd (str (or (get-any item :cwd "cwd") ""))
        bucket (str-or (get-any item :bucket "bucket") "active")
        summary (str (or (get-any item :summary "summary") ""))
        approval (get-any item :approval "approval")
        detail (or (when (map? approval) (get-any approval :detail "detail"))
                   (clean-snippet (get-any item :preview :detail "preview" "detail") 220))
        last-act (or (get-any item :last-activity :last_activity :last-activity-ms "last_activity") 0)
        base {:entity-id eid
              :entity-type :session
              :id pane-id
              :tab-id tab-id
              :title title
              :harness harness
              :status status
              :unread? unread?
              :blocked? blocked?
              :frozen? frozen?
              :yolo? (boolean (get-any item :yolo? :yolo "yolo"))
              :project project
              :cwd cwd
              :host host
              :bucket bucket
              :summary summary
              :detail (str (or detail ""))
              :watchdog-reason (str (or (get-any item :watchdog-reason :watchdog_reason "watchdog_reason") ""))
              :approval approval
              :last-activity-ms last-act}]
    (assoc base :quick-actions (session-quick-actions base))))

(defn- session-sort-key [s]
  (let [rank (cond
               (:blocked? s) 0
               (= (:status s) :working) 1
               (:unread? s) 2
               (= (:status s) :done) 3
               (= (:status s) :frozen) 4
               :else 5)
        b-rank (if (= (:bucket s) "active") 0 1)]
    (str b-rank "-" rank "-" (String/downcase (str (:title s))))))

;; ── Station Inbox Thread Grouping & Quick Actions ────────────────────────────

(defn thread-quick-actions [th]
  (let [unread? (:unread? th)
        archived? (:archived? th)
        claimed? (:claimed? th)
        task? (= (:kind th) "task")]
    (cond-> [{:id "reply" :label "Reply" :op :thread/reply :style :accent :needs-text? true}
             {:id "dispatch" :label "Run Agent" :op :thread/dispatch :style :primary}]
      (and task? (not claimed?) (not archived?))
      (conj {:id "claim" :label "Claim" :op :thread/claim :style :ghost})

      (not archived?)
      (conj {:id "done" :label "Done" :op :thread/done :style :approve})

      (and unread? (not archived?))
      (conj {:id "mark-read" :label "Read" :op :thread/mark-read :style :ghost})

      (not archived?)
      (conj {:id "archive" :label "Archive" :op :thread/archive :style :ghost})

      archived?
      (conj {:id "unarchive" :label "Restore" :op :thread/unarchive :style :ghost}))))

(defn group-inbox-threads
  "Group raw Station Inbox message maps into canonical Tailnet thread entities.
   opts: {:archived-ids #{...} :read-ids #{...} :claimed-ids #{...} :pending-notif-msg-ids #{...} :include-archived? bool}"
  [messages opts]
  (let [archived-ids (or (:archived-ids opts) #{})
        read-ids (or (:read-ids opts) #{})
        claimed-ids (or (:claimed-ids opts) #{})
        pending-ids (or (:pending-notif-msg-ids opts) #{})
        include-archived? (boolean (:include-archived? opts))
        grouped (reduce
                  (fn [acc m]
                    (let [mid (str-or (get-any m :id "id") "")
                          tkey (str-or (get-any m :thread "thread") mid)]
                      (if (= (count tkey) 0)
                        acc
                        (update acc tkey (fnil conj []) m))))
                  {}
                  (or messages []))
        threads
        (vec
          (keep
            (fn [[tkey ms]]
              (let [sorted-ms (vec (sort-by #(str (or (get-any % :created "created") "")) ms))
                    latest (last sorted-ms)
                    first-m (first sorted-ms)
                    latest-id (str-or (get-any latest :id "id") tkey)
                    all-ids (mapv #(str-or (get-any % :id "id") "") sorted-ms)
                    archived? (or (contains? archived-ids tkey)
                                  (contains? archived-ids latest-id)
                                  (and (> (count all-ids) 0)
                                       (every? #(contains? archived-ids %) all-ids)))
                    claimed? (boolean (or (contains? claimed-ids tkey)
                                          (contains? claimed-ids latest-id)
                                          (some #(some? (get-any % :claim :claimed_by "claim" "claimed_by")) sorted-ms)))
                    read? (boolean (or archived?
                                       (contains? read-ids tkey)
                                       (contains? read-ids latest-id)
                                       (= true (get-any latest :read "read"))))
                    kind (str-or (get-any latest :kind "kind")
                                 (str-or (get-any first-m :kind "kind") "message"))
                    blocked? (boolean (and (not archived?)
                                           (or (contains? pending-ids latest-id)
                                               (some #(contains? pending-ids %) all-ids)
                                               (and (= kind "task") (not claimed?)))))
                    unread? (not read?)
                    status (cond
                             archived? :archived
                             blocked? :needs-action
                             claimed? :claimed
                             unread? :unread
                             :else :open)
                    sender (str-or (get-any latest :sender "sender") "unknown")
                    topic (str-or (get-any latest :topic "topic")
                                  (str-or (get-any first-m :topic "topic") "general"))
                    title (str-or (get-any first-m :title "title")
                                  (str-or (get-any latest :title "title") topic))
                    updated-at (str (or (get-any latest :created "created") ""))
                    preview (clean-snippet (get-any latest :body "body") 180)
                    participants (vec (distinct (keep #(let [s (str (or (get-any % :sender "sender") ""))]
                                                         (when (> (count s) 0) s))
                                                      sorted-ms)))
                    compact-msgs (mapv (fn [m]
                                         {:id (str-or (get-any m :id "id") "")
                                          :sender (str-or (get-any m :sender "sender") "unknown")
                                          :created (str (or (get-any m :created "created") ""))
                                          :kind (str-or (get-any m :kind "kind") "message")
                                          :body (let [b (str (or (get-any m :body "body") ""))]
                                                  (if (> (count b) 1200) (str (subs b 0 1200) "…") b))})
                                       (take-last 8 sorted-ms))]
                (when (or include-archived? (not archived?))
                  (let [base {:entity-id (str "thread/" tkey)
                              :entity-type :thread
                              :id tkey
                              :latest-msg-id latest-id
                              :title title
                              :topic topic
                              :kind kind
                              :sender sender
                              :participants participants
                              :message-count (count sorted-ms)
                              :preview preview
                              :unread? unread?
                              :blocked? blocked?
                              :claimed? claimed?
                              :archived? archived?
                              :status status
                              :updated-at updated-at
                              :messages compact-msgs}]
                    (assoc base :quick-actions (thread-quick-actions base))))))
            grouped))]
    ;; Sort newest first, with blocked/needs-action threads surfaced first
    (vec (sort (fn [a b]
                 (let [pa (if (:blocked? a) 0 (if (:unread? a) 1 2))
                       pb (if (:blocked? b) 0 (if (:unread? b) 1 2))]
                   (if (not= pa pb)
                     (- pa pb)
                     (compare (str (:updated-at b)) (str (:updated-at a))))))
               threads))))

;; ── Canonical 5-Tuple Datom Projection [e a v tx added?] ─────────────────────

(def session-datom-attrs
  [[:entity/type :entity-type]
   [:session/id :id]
   [:session/tab-id :tab-id]
   [:session/title :title]
   [:session/harness :harness]
   [:session/status :status]
   [:session/unread? :unread?]
   [:session/blocked? :blocked?]
   [:session/frozen? :frozen?]
   [:session/yolo? :yolo?]
   [:session/project :project]
   [:session/cwd :cwd]
   [:session/host :host]
   [:session/bucket :bucket]
   [:session/summary :summary]
   [:session/detail :detail]
   [:session/last-activity-ms :last-activity-ms]
   [:session/quick-actions :quick-actions]])

(def thread-datom-attrs
  [[:entity/type :entity-type]
   [:thread/id :id]
   [:thread/latest-msg-id :latest-msg-id]
   [:thread/title :title]
   [:thread/topic :topic]
   [:thread/kind :kind]
   [:thread/sender :sender]
   [:thread/participants :participants]
   [:thread/message-count :message-count]
   [:thread/preview :preview]
   [:thread/unread? :unread?]
   [:thread/blocked? :blocked?]
   [:thread/claimed? :claimed?]
   [:thread/archived? :archived?]
   [:thread/status :status]
   [:thread/updated-at :updated-at]
   [:thread/quick-actions :quick-actions]])

(defn entity->datoms [entity attr-spec tx added?]
  (let [eid (:entity-id entity)]
    (reduce (fn [acc [a k]]
              (conj acc [eid a (get entity k) tx (boolean added?)]))
            []
            attr-spec)))

(defn compute-counts [sessions threads]
  {:sessions (count sessions)
   :active-sessions (count (filter #(= (:bucket %) "active") sessions))
   :working (count (filter #(= (:status %) :working) sessions))
   :blocked (count (filter :blocked? sessions))
   :unread-sessions (count (filter :unread? sessions))
   :threads (count threads)
   :unread-threads (count (filter :unread? threads))
   :blocked-threads (count (filter :blocked? threads))})

(defn build-snapshot
  "Build a canonical Tailnet Sync snapshot containing sessions, threads, counts, and 5-tuple Datoms."
  [{:keys [tx ts host user session triage messages inbox-opts]}]
  (let [t (or tx 1)
        now (or ts 0)
        sessions (vec (sort-by session-sort-key (mapv project-session (or triage []))))
        threads (group-inbox-threads (or messages []) (or inbox-opts {}))
        s-datoms (reduce (fn [acc s] (into acc (entity->datoms s session-datom-attrs t true))) [] sessions)
        t-datoms (reduce (fn [acc th] (into acc (entity->datoms th thread-datom-attrs t true))) [] threads)]
    {:ok true
     :schema schema-version
     :mode :full
     :tx t
     :ts now
     :host (str-or host "127.0.0.1")
     :user (str-or user "unknown")
     :session (str-or session "default")
     :counts (compute-counts sessions threads)
     :sessions sessions
     :threads threads
     :datoms (into s-datoms t-datoms)}))

(defn- index-by-eid [coll]
  (reduce (fn [m x] (assoc m (:entity-id x) x)) {} coll))

(defn- diff-entity-map [prev-map next-map attr-spec tx]
  (let [all-ids (distinct (into (vec (keys prev-map)) (keys next-map)))]
    (reduce
      (fn [acc eid]
        (let [p (get prev-map eid)
              n (get next-map eid)]
          (cond
            ;; Removed entity: emit retractions for all attributes
            (and (some? p) (nil? n))
            (-> acc
                (update :datoms into (entity->datoms p attr-spec tx false))
                (update :removed conj eid))

            ;; Added entity: emit assertions for all attributes
            (and (nil? p) (some? n))
            (-> acc
                (update :datoms into (entity->datoms n attr-spec tx true))
                (update :changed conj n))

            ;; Existing entity: diff each attribute
            :else
            (let [attr-deltas
                  (reduce
                    (fn [ds [a k]]
                      (let [pv (get p k)
                            nv (get n k)]
                        (if (= pv nv)
                          ds
                          (-> ds
                              (conj [eid a pv tx false])
                              (conj [eid a nv tx true])))))
                    []
                    attr-spec)]
              (if (> (count attr-deltas) 0)
                (-> acc
                    (update :datoms into attr-deltas)
                    (update :changed conj n))
                acc)))))
      {:datoms [] :changed [] :removed []}
      all-ids)))

(defn diff-snapshots
  "Compute exact incremental Datom retractions & assertions between two snapshots."
  [prev-snap next-snap tx ts]
  (let [s-diff (diff-entity-map (index-by-eid (or (:sessions prev-snap) []))
                                (index-by-eid (or (:sessions next-snap) []))
                                session-datom-attrs tx)
        t-diff (diff-entity-map (index-by-eid (or (:threads prev-snap) []))
                                (index-by-eid (or (:threads next-snap) []))
                                thread-datom-attrs tx)
        all-datoms (into (:datoms s-diff) (:datoms t-diff))]
    {:ok true
     :schema schema-version
     :mode :delta
     :since-tx (or (:tx prev-snap) 0)
     :tx tx
     :ts (or ts 0)
     :changed? (> (count all-datoms) 0)
     :counts (:counts next-snap)
     :sessions-changed (:changed s-diff)
     :threads-changed (:changed t-diff)
     :removed-ids (into (:removed s-diff) (:removed t-diff))
     :datoms all-datoms}))

(defn scope-snapshot
  "Filter a snapshot by a Tailnet grant scope (matching session project/title/cwd)."
  [snap scope]
  (let [sc (trim (str (or scope "")))]
    (if (= (count sc) 0)
      snap
      (let [sc-l (String/downcase sc)
            match? (fn [s]
                     (let [hay (String/downcase (str (:title s) " " (:project s) " " (:cwd s)))]
                       (and (some? (index-of hay sc-l)) (>= (index-of hay sc-l) 0))))
            kept-sessions (vec (filter match? (or (:sessions snap) [])))
            kept-eids (set (map :entity-id kept-sessions))
            ;; Scoped grants see matching sessions; inbox threads are kept only if unscoped
            kept-datoms (vec (filter (fn [d] (contains? kept-eids (first d))) (or (:datoms snap) [])))]
        (assoc snap
               :sessions kept-sessions
               :threads []
               :counts (compute-counts kept-sessions [])
               :datoms kept-datoms)))))

;; ── SSE Framing & Incremental Parser (Zero-Dependency) ───────────────────────

(defn format-sse-event [event-name tx fmt payload]
  (let [encoded (sanitize-sse-line (encode-payload fmt payload))]
    (str "event: " (name event-name) "\n"
         "id: " tx "\n"
         "data: " encoded "\n\n")))

(defn format-sse-keepalive [tx]
  (str ": keepalive " tx "\n\n"))

(defn parse-sse-chunk
  "Parse an incoming SSE stream buffer into {:events [...] :rest remaining-buf}."
  [buf]
  (let [norm (String/replace (str (or buf "")) "\r\n" "\n")]
    (loop [rem norm events []]
      (let [sep (index-of rem "\n\n")]
        (if (or (nil? sep) (< sep 0))
          {:events events :rest rem}
          (let [block (subs rem 0 sep)
                next-rem (subs rem (+ sep 2) (count rem))
                lines (String/split block "\n")
                parsed (reduce
                         (fn [m ln]
                           (cond
                             (starts-with? ln ":") m
                             (starts-with? ln "event:") (assoc m :event (trim (subs ln 6 (count ln))))
                             (starts-with? ln "id:") (assoc m :id (trim (subs ln 3 (count ln))))
                             (starts-with? ln "data:") (assoc m :data (str (if (:data m) (str (:data m) "\n") "")
                                                                           (trim (subs ln 5 (count ln)))))
                             :else m))
                         {}
                         lines)]
            (recur next-rem (if (or (:data parsed) (:event parsed)) (conj events parsed) events))))))))

;; ── Reusable Pure-Enchant Client Datom Store Materializer ────────────────────
;; External Enchant clients (CLI, overlays, launchers, peer nodes) can use these
;; functions directly to maintain a live materialized view of workstation sessions
;; and Station Inbox threads from /api/tailnet/snapshot and /api/tailnet/stream.

(defn empty-client-store []
  {:tx 0 :ts 0 :entities {} :counts {}})

(defn apply-datoms
  "Fold a sequence of 5-tuple Datoms [e a v tx added?] into a client store."
  [store datoms tx]
  (let [ents (reduce
               (fn [m d]
                 (let [e (nth d 0)
                       a (keyword (nth d 1))
                       v (nth d 2)
                       added? (boolean (nth d 4))]
                   (if added?
                     (assoc-in m [e a] v)
                     (let [cur (get m e)
                           next-e (if (and (map? cur) (= (get cur a) v))
                                    (dissoc cur a)
                                    cur)]
                       (if (or (nil? next-e) (empty? next-e))
                         (dissoc m e)
                         (assoc m e next-e))))))
               (or (:entities store) {})
               (or datoms []))]
    (assoc store
           :tx (max (or (:tx store) 0) (or tx 0))
           :entities ents)))

(defn apply-snapshot
  "Replace client store contents from a full Tailnet snapshot map."
  [store snap]
  (let [fresh (apply-datoms (empty-client-store) (or (:datoms snap) (get snap "datoms") []) (or (:tx snap) (get snap "tx") 0))]
    (assoc fresh
           :ts (or (:ts snap) (get snap "ts") 0)
           :host (or (:host snap) (get snap "host"))
           :user (or (:user snap) (get snap "user"))
           :session (or (:session snap) (get snap "session"))
           :counts (or (:counts snap) (get snap "counts") {}))))

(defn apply-sse-event
  "Apply a parsed SSE event ({:event \"snapshot\"|\"datoms\" :data \"...\"}) to a client store."
  [store ev]
  (let [ev-name (str (or (:event ev) "datoms"))
        payload (try (decode-payload (:data ev) "application/edn") (catch _ nil))]
    (cond
      (not (map? payload)) store
      (= ev-name "snapshot") (apply-snapshot store payload)
      (= ev-name "datoms")
      (let [tx (or (:tx payload) (get payload "tx") (:tx store))
            next-st (apply-datoms store (or (:datoms payload) (get payload "datoms") []) tx)]
        (cond-> next-st
          (or (:counts payload) (get payload "counts"))
          (assoc :counts (or (:counts payload) (get payload "counts")))))
      :else store)))

(defn store-sessions
  "Extract sorted active agent session maps from a client Datom store."
  [store]
  (let [ents (vals (or (:entities store) {}))]
    (vec (sort-by
           (fn [e]
             (str (if (= (get e :session/bucket) "active") "0-" "1-")
                  (if (get e :session/blocked?) "0-" (if (= (get e :session/status) :working) "1-" "2-"))
                  (String/downcase (str (or (get e :session/title) "")))))
           (filter #(= (keyword (get % :entity/type)) :session) ents)))))

(defn store-threads
  "Extract sorted Station Inbox thread maps from a client Datom store."
  [store]
  (let [ents (vals (or (:entities store) {}))]
    (vec (sort (fn [a b]
                 (let [pa (if (get a :thread/blocked?) 0 (if (get a :thread/unread?) 1 2))
                       pb (if (get b :thread/blocked?) 0 (if (get b :thread/unread?) 1 2))]
                   (if (not= pa pb)
                     (- pa pb)
                     (compare (str (or (get b :thread/updated-at) ""))
                              (str (or (get a :thread/updated-at) ""))))))
               (filter #(= (keyword (get % :entity/type)) :thread) ents)))))

;; ── Pure-Enchant Tailnet HTTP Client Helpers (Reusable Over ec.tcp/*) ────────

(defn- http-exchange [host port method path body-str ctype token]
  (let [fd (ec.tcp/connect host (if (int? port) port 7744))]
    (try
      (let [auth-hdr (if (and (string? token) (> (count token) 0))
                       (str "X-Loom-Token: " token "\r\n")
                       "")
            req (if (= method "POST")
                  (str "POST " path " HTTP/1.1\r\nHost: " host ":" port "\r\n"
                       auth-hdr
                       "Content-Type: " ctype "\r\nContent-Length: " (ec.str/byte-size body-str)
                       "\r\nConnection: close\r\n\r\n" body-str)
                  (str "GET " path " HTTP/1.1\r\nHost: " host ":" port "\r\n"
                       auth-hdr
                       "Accept: " ctype "\r\nConnection: close\r\n\r\n"))]
        (ec.unix/write fd req)
        (let [raw (loop [acc "" tries 0]
                    (if (>= tries 160)
                      acc
                      (let [ev (ec.pty/poll [] [fd] 25)]
                        (if (> (count (:fds ev)) 0)
                          (let [ch (ec.unix/read fd 65536)]
                            (cond
                              (= ch :eof) acc
                              (some? ch) (recur (str acc ch) (+ tries 1))
                              :else (recur acc (+ tries 1))))
                          (recur acc (+ tries 1))))))
              sep (index-of raw "\r\n\r\n")]
          (if (and (some? sep) (>= sep 0))
            (subs raw (+ sep 4) (count raw))
            raw)))
      (finally
        (try (ec.unix/close fd) (catch _ nil))))))

(defn fetch-snapshot
  "Fetch a Tailnet Sync snapshot (EDN by default) from a Loomux workstation."
  [host port & [opts]]
  (let [fmt (or (:format opts) :edn)
        since-tx (:since-tx opts)
        local? (:local? opts)
        qs (str "?format=" (name fmt)
                (when (and (int? since-tx) (> since-tx 0)) (str "&since_tx=" since-tx))
                (when local? "&local=1"))
        raw (http-exchange host port "GET" (str "/api/tailnet/snapshot" qs) "" (content-type-for fmt) (:token opts))]
    (decode-payload raw (content-type-for fmt))))

(defn post-action
  "Send a bi-directional quick action (EDN by default) to a Loomux workstation."
  [host port action & [opts]]
  (let [fmt (or (:format opts) :edn)
        ctype (content-type-for fmt)
        body (encode-payload fmt action)
        raw (http-exchange host port "POST" (str "/api/tailnet/action?format=" (name fmt)) body ctype (:token opts))]
    (decode-payload raw ctype)))
