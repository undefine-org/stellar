;; Loomux Codex watch: a passive listener on the user's Codex app-server daemon.
;;
;; The Codex terminal in a pane is a client of the shared daemon
;; ($CODEX_HOME/app-server-control/app-server-control.sock), so the pane's
;; process owns no rollout and hooks fire from the daemon. The daemon does
;; broadcast `thread/started` and `thread/status/changed` to every connection
;; without subscribing, so one idle socket tells loom-mux, with no polling:
;;   - when a thread becomes active (to match it to the pane that sent Enter)
;;   - whether it is working, waiting on approval/input, or idle.
;; It never starts, resumes or subscribes to threads, and never starts the
;; daemon: without one, Codex panes simply stay unbound.
;;
;; Event-loop use: put (pending-fds) in the poll set, call (drain-fd! fd) when
;; ready, call (tick! now) every loop, and consume (take-activations!).

(ns stellar.core.codex-watch
  (:require [stellar.core.conversation :as conv]))

(defn- s [v] (if (nil? v) "" (str v)))

;; ── WebSocket framing (RFC 6455, client side) ───────────────────────────────

(defn- be-bytes [n width]
  (loop [i 0 acc '() v n]
    (if (>= i width) (vec acc) (recur (+ i 1) (conj acc (mod v 256)) (quot v 256)))))

(defn encode-frame
  "A masked client frame. The all-zero mask key is legal and leaves the payload
   as is; masking only matters against browser cache poisoning, not on a
   private Unix socket."
  [opcode payload]
  (let [n (ec.str/byte-size (ec.data.bytes/from-iolist [payload]))
        len-hdr (cond
                  (< n 126) [(+ 128 n)]
                  (< n 65536) (into [254] (be-bytes n 2))
                  :else (into [255] (be-bytes n 8)))]
    (ec.data.bytes/from-iolist [(+ 128 opcode) len-hdr [0 0 0 0] payload])))

(defn decode-frames
  "Split complete frames off `buf` (bytes). Returns {:frames [{:op :fin :payload}] :rest bytes}."
  [buf]
  (loop [b buf frames []]
    (let [n (ec.str/byte-size b)]
      (if (< n 2)
        {:frames frames :rest b}
        (let [h (ec.data.bytes/part b 0 (min n 14))
              b0 (ec.data.bytes/at h 0)
              b1 (ec.data.bytes/at h 1)
              masked? (>= b1 128)
              l7 (mod b1 128)
              [len hdr] (cond
                          (< l7 126) [l7 2]
                          (= l7 126) (if (>= n 4) [(+ (* 256 (ec.data.bytes/at h 2)) (ec.data.bytes/at h 3)) 4] [nil 4])
                          :else (if (>= n 10) [(ec.data.bytes/decode-unsigned (ec.data.bytes/part h 2 8)) 10] [nil 10]))
              hdr (if masked? (+ hdr 4) hdr)]
          (if (or (nil? len) (< n (+ hdr len)))
            {:frames frames :rest b}
            (recur (ec.data.bytes/part b (+ hdr len) (- n hdr len))
                   (conj frames {:op (mod b0 16) :fin (>= b0 128)
                                 :payload (ec.data.bytes/part b hdr len)}))))))))

;; ── Thread table: the pure reducer over daemon messages ─────────────────────
;; threads: {id {:cwd :sub? :status :state :since}}

(defn- thread-info [t]
  {:transcript (get t "path")
   :cwd (conv/normalize-dir (get t "cwd"))
   :sub? (or (some? (get t "agentRole")) (some? (get t "agentNickname")))})

(defn rollout-blocks
  "Only public message events. Newer Codex builds wrap these in item_completed.
   Never expose reasoning, tools or injected response_item context."
  [raw]
  (reduce
    (fn [blocks line]
      (let [event (try (ec.data.codec.json/decode line) (catch _ nil))
            p (get event "payload")
            kind (get p "type")
            item (when (= kind "item_completed") (get p "item"))
            user? (or (= kind "user_message") (= (get item "type") "UserMessage"))
            agent? (or (= kind "agent_message") (= (get item "type") "AgentMessage"))]
        (if (and (= "event_msg" (get event "type")) (or user? agent?))
          (let [body (if item
                       (join "\n" (keep (fn [part]
                                           (when (and (map? part)
                                                      (contains? #{"text" "Text"} (get part "type"))
                                                      (string? (get part "text")))
                                             (get part "text")))
                                         (get item "content")))
                       (get p "message"))
                id (str "codex-" (get event "timestamp") "-" (ec.io.crypto/term-hash body))]
            (if (and (string? body) (> (count (trim body)) 0))
              (conj blocks (if user?
                             {:id id :type "user" :text body}
                             {:id id :type "assistant" :markdown body}))
              blocks))
          blocks)))
    [] (String/split raw "\n")))

;; One entry bounds retention independently of how many sessions the phone visits.
(def *last-rollout* (atom nil))

(defn transcript-blocks [session path]
  (when (and (string? session) (> (count session) 0) (string? path)
             (starts-with? path "/") (ends-with? path (str "-" session ".jsonl")))
    (try
      (let [[status stat] (ec.io.fs/stat path)
            key [path (:size stat) (:mtime stat)]
            cached @*last-rollout*]
        (when (and (= :ok status) (= :regular (:type stat)))
          (if (= key (:key cached))
            (:blocks cached)
            (let [result (ec.sys/cmd "sh" ["-c"
                            ;; Large tool results can push the last human turn out
                            ;; of a small tail. Filter before decoding on the PTY loop.
                            "tail -c 4194304 \"$1\" | LC_ALL=C grep -E '\"(UserMessage|AgentMessage|user_message|agent_message)\"' | tail -c 196608"
                            "loomux" path])
                  raw (if (vector? result) (first result) result)
                  blocks (rollout-blocks raw)]
              (reset! *last-rollout* {:key key :blocks blocks})
              blocks))))
      (catch _ nil))))

(defn apply-message
  "Fold one decoded daemon message into {:threads :activations :wants}.
   :activations gets {:thread :at} when a thread turns active; :wants lists
   thread ids whose folder is unknown (callers send thread/read)."
  [model msg now]
  (let [method (get msg "method")
        params (get msg "params")]
    (cond
      (= method "thread/started")
      (let [t (get params "thread")
            id (get t "id")]
        (if (nil? id) model
          (update-in model [:threads id] #(merge % (thread-info t)))))

      (= method "thread/status/changed")
      (let [id (get params "threadId")
            st (conv/codex-thread-state (get params "status"))
            prev (get-in model [:threads id])
            turned-active? (and (contains? #{"working" "blocked"} st)
                                (not (contains? #{"working" "blocked"} (:state prev))))]
        (if (nil? id) model
          ;; In interpreted modules cond-> gensyms on each status change.
          (let [changed (update-in model [:threads id] #(assoc (or % {}) :state st :since now))
                activated (if (and turned-active? (not (:sub? prev)))
                            (update changed :activations conj {:thread id :at now})
                            changed)]
            (if (nil? (:cwd prev)) (update activated :wants conj id) activated))))

      ;; thread/read responses carry the thread.
      (and (nil? method) (map? (get-in msg ["result" "thread"])))
      (let [t (get-in msg ["result" "thread"])
            id (get t "id")]
        (if (nil? id) model (update-in model [:threads id] #(merge % (thread-info t)))))

      :else model)))

;; ── Connection ───────────────────────────────────────────────────────────────

(def *conn* (atom {:fd nil :phase :closed :buf nil :frag nil :next-try 0 :seq 10 :asked #{}}))
(def *model* (atom {:threads {} :activations [] :wants []}))

(defn socket-path []
  (let [home (or (let [v (try (ec.sys/env "CODEX_HOME") (catch _ nil))] (when (> (count (s v)) 0) v))
                 (str (s (try (ec.sys/env "HOME") (catch _ ""))) "/.codex"))]
    (str home "/app-server-control/app-server-control.sock")))

(defn pending-fds [] (if-let [fd (:fd @*conn*)] [fd] []))

(defn connected? [] (= :ready (:phase @*conn*)))

(defn- close! [now]
  (when-let [fd (:fd @*conn*)] (try (ec.unix/close fd) (catch _ nil)))
  (swap! *conn* assoc :fd nil :phase :closed :buf nil :frag nil :next-try (+ now 10000) :asked #{})
  (swap! *model* assoc :threads {}))

(defn- send-json! [obj]
  (when-let [fd (:fd @*conn*)]
    (when (= :closed (ec.unix/write fd (encode-frame 1 (ec.data.codec.json/encode obj))))
      (close! 0))))

(defn- request! [method params]
  (let [id (:seq (swap! *conn* update :seq inc))]
    (send-json! {"id" id "method" method "params" params})))

(defn- connect! [now]
  (let [fd (try (ec.unix/try-connect (socket-path)) (catch _ nil))]
    (if (nil? fd)
      (swap! *conn* assoc :next-try (+ now 10000))
      (let [key (ec.io.crypto/b64-encode (ec.io.crypto/rand-bytes 16))]
        (swap! *conn* assoc :fd fd :phase :handshake :buf (ec.data.bytes/from-iolist []) :next-try (+ now 10000))
        (ec.unix/write fd (str "GET / HTTP/1.1\r\nHost: localhost\r\nUpgrade: websocket\r\n"
                               "Connection: Upgrade\r\nSec-WebSocket-Key: " key
                               "\r\nSec-WebSocket-Version: 13\r\n\r\n"))))))

(defn tick!
  "Reconnect at most every 10 s, and ask the daemon about threads whose folder
   is unknown."
  [now]
  (let [c @*conn*]
    (when (and (= :closed (:phase c)) (>= now (:next-try c)))
      (connect! now))
    ;; :asked deduplicates the batch as each request is issued.
    (when (and (connected?) (seq (:wants @*model*)))
      (let [wants (:wants @*model*)]
        (swap! *model* assoc :wants [])
        (doseq [id wants]
          (when-not (contains? (:asked @*conn*) id)
            (swap! *conn* update :asked conj id)
            (request! "thread/read" {"threadId" id})))))))

(defn- on-text!
  "`payload` stays bytes: `str` on a fresh ec.bytes/part slice can render the
   value (\"#bytes<167>\") instead of its text, and ec.json/decode reads bytes."
  [payload now]
  (when-let [msg (try (ec.data.codec.json/decode payload) (catch _ nil))]
    (when (map? msg)
      (swap! *model* apply-message msg now))))

(defn- on-frames! [frames now]
  (doseq [f frames]
    (let [op (:op f)]
      (cond
        (= op 8) (close! now)
        (= op 9) (when-let [fd (:fd @*conn*)] (ec.unix/write fd (encode-frame 10 (:payload f))))
        (or (= op 1) (= op 0))
        (let [acc (if (= op 0) (ec.data.bytes/from-iolist [(or (:frag @*conn*) "") (:payload f)]) (:payload f))]
          (if (:fin f)
            (do (swap! *conn* assoc :frag nil) (on-text! acc now))
            (swap! *conn* assoc :frag acc)))
        :else nil))))

(defn drain-buffer! [now]
  (let [r (decode-frames (:buf @*conn*))]
    (swap! *conn* assoc :buf (:rest r))
    (on-frames! (:frames r) now)))

(defn drain-fd!
  "Read what the daemon sent. Safe to call when `fd` is not ours."
  [fd now]
  (when (= fd (:fd @*conn*))
    (let [chunk (ec.unix/read fd 262144)]
      (cond
        (= chunk :eof) (close! now)
        (nil? chunk) nil
        :else
        (let [buf (ec.data.bytes/from-iolist [(:buf @*conn*) chunk])]
          (if (= :handshake (:phase @*conn*))
            (let [text (str buf)
                  end (index-of text "\r\n\r\n")]
              (cond
                (or (nil? end) (< end 0)) (swap! *conn* assoc :buf buf)
                (not (starts-with? text "HTTP/1.1 101")) (close! now)
                :else
                (do (swap! *conn* assoc :phase :ready
                           :buf (ec.data.bytes/part buf (+ end 4) (- (ec.str/byte-size buf) end 4)))
                    (send-json! {"id" 1 "method" "initialize"
                                 "params" {"clientInfo" {"name" "loom_mux_watch" "version" "1"}}})
                    (send-json! {"method" "initialized" "params" {}})
                    (drain-buffer! now))))
            (do (swap! *conn* assoc :buf buf)
                (drain-buffer! now))))))))

(defn take-activations! []
  (let [acts (:activations @*model*)]
    (swap! *model* assoc :activations [])
    acts))

(defn thread [id] (get-in @*model* [:threads id]))

(defn mobile-blocks [id]
  (when (some? id)
    (let [t (thread id)]
      ;; A watch running before a live upgrade already knows the cwd but
      ;; didn't retain the path. Refresh once, without subscribing to turns.
      (when (and (nil? (:transcript t)) (connected?) (not (:mobile-requested t)))
        (swap! *model* assoc-in [:threads id :mobile-requested] true)
        (swap! *conn* update :asked disj id)
        (swap! *model* update :wants conj id))
      (transcript-blocks id (:transcript t)))))
