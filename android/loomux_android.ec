;; Loomux On-Device Enchant Native Runtime (runs inside libenchant_android.so)
;; Compiled with `enchant-native image --keep-repl` -> assets/loomux.ecimg
;;
;; Uniquely Enchanted Phone Peer Node:
;;  - Local-first EAVT Datom store persisted to <filesDir>/loomux-datoms.json
;;  - Hot-loaded user init.ec (def-prompt!, def-mobile-rule!, def-theme!)
;;  - On-device triage classifier & privacy/biometric firewall
;;  - On-device executable .ec.org notebook cell evaluator
;;  - Offline action queue + Phone-as-MCP-Tool local evaluator

(ns android.events)
(defn start! [] :ok)

(ns android.debug)
(defn start! [_port] :ok)

(ns loomux.mobile)

(def *device-state* (atom {:booted true
                           :eval-count 0
                           :server-url ""
                           :files-dir ""
                           :theme "cassette-braun"
                           :last-sessions []
                           :last-inbox []
                           :offline-queue []
                           :prompts {}
                           :mobile-rules []
                           :init-loaded false
                           :init-hash ""
                           :datoms []
                           :datom-tx 0
                           :pending-txs []}))

(defn- str-has? [s sub]
  (let [i (index-of (str s) (str sub))]
    (and (some? i) (>= i 0))))

(defn- safe-lower [s]
  (let [raw (str (or s ""))]
    (try (lower-case raw) (catch _ raw))))

(defn- now-ms []
  (try (ec.sys/time-ms) (catch _ (:datom-tx @*device-state*))))

(defn- datom-file []
  (let [d (:files-dir @*device-state*)]
    (when (and (string? d) (> (count d) 0))
      (str d "/loomux-datoms.json"))))

(defn- init-cache-file []
  (let [d (:files-dir @*device-state*)]
    (when (and (string? d) (> (count d) 0))
      (str d "/init-cache.ec"))))

(defn save-datoms! []
  (let [p (datom-file)]
    (when p
      (try
        (let [s @*device-state*]
          (ec.io.fs/write p (ec.data.codec.json/encode {:tx (:datom-tx s)
                                          :datoms (:datoms s)
                                          :pending (:pending-txs s)
                                          :queue (:offline-queue s)})))
        (catch _ nil)))))

(defn load-datoms! []
  (let [p (datom-file)]
    (when p
      (try
        (let [raw (ec.io.fs/read p)]
          (when (and (string? raw) (> (count raw) 0))
            (let [d (ec.data.codec.json/decode raw)]
              (when (map? d)
                (swap! *device-state* assoc
                       :datom-tx (or (get d "tx") 0)
                       :datoms (or (get d "datoms") [])
                       :pending-txs (or (get d "pending") [])
                       :offline-queue (or (get d "queue") []))))))
        (catch _ nil)))))

;; --- Local-First EAVT Datom Store ---

(defn datom-assert!
  "Assert a Datom [entity attr value] locally and optionally queue for workstation sync."
  ([e a v] (datom-assert! e a v true))
  ([e a v queue-sync?]
   (let [tx (+ (:datom-tx @*device-state*) 1)
         fact {:e (str e) :a (str a) :v v :t tx :added true}]
     (swap! *device-state* (fn [s]
                             (let [kept (vec (filter (fn [f]
                                                       (not (and (= (get f "e" (:e f)) (str e))
                                                                 (= (get f "a" (:a f)) (str a)))))
                                                     (:datoms s)))
                                   next-d (conj kept fact)
                                   next-p (if queue-sync? (conj (:pending-txs s) fact) (:pending-txs s))]
                               (assoc s :datom-tx tx :datoms next-d :pending-txs next-p))))
     (save-datoms!)
     fact)))

(defn datom-retract! [e a]
  (let [tx (+ (:datom-tx @*device-state*) 1)
        fact {:e (str e) :a (str a) :v nil :t tx :added false}]
    (swap! *device-state* (fn [s]
                            (let [kept (vec (filter (fn [f]
                                                      (not (and (= (get f "e" (:e f)) (str e))
                                                                (= (get f "a" (:a f)) (str a)))))
                                                    (:datoms s)))]
                              (assoc s :datom-tx tx :datoms kept :pending-txs (conj (:pending-txs s) fact)))))
    (save-datoms!)
    fact))

(defn datom-q
  "Query local Datoms by optional {:e :a :v} map."
  [pat]
  (let [pe (or (:e pat) (get pat "e"))
        pa (or (:a pat) (get pat "a"))
        pv (or (:v pat) (get pat "v"))
        ds (:datoms @*device-state*)]
    (vec (filter (fn [f]
                   (let [fe (or (:e f) (get f "e"))
                         fa (or (:a f) (get f "a"))
                         fv (if (contains? f :v) (:v f) (get f "v"))]
                     (and (or (nil? pe) (= (str fe) (str pe)))
                          (or (nil? pa) (= (str fa) (str pa)))
                          (or (nil? pv) (= fv pv)))))
                 ds))))

(defn datom-pull [e]
  (let [facts (datom-q {:e (str e)})]
    (reduce (fn [acc f]
              (let [a (str (or (:a f) (get f "a")))
                    v (if (contains? f :v) (:v f) (get f "v"))]
                (assoc acc a v)))
            {:e (str e)} facts)))

(defn datom-pending [] (:pending-txs @*device-state*))

(defn datom-drain-txs! []
  (let [txs (:pending-txs @*device-state*)]
    (swap! *device-state* assoc :pending-txs [])
    (save-datoms!)
    txs))

(defn datom-ingest-sync! [sessions inbox]
  (let [tx (+ (:datom-tx @*device-state*) 1)
        s-facts (reduce (fn [acc sess]
                          (let [sid (str "session/" (or (get sess "id") ""))]
                            (-> acc
                                (conj {:e sid :a "session/title" :v (str (or (get sess "title") "")) :t tx :added true})
                                (conj {:e sid :a "session/state" :v (str (or (get sess "state") "")) :t tx :added true})
                                (conj {:e sid :a "session/project" :v (str (or (get sess "project") "")) :t tx :added true})
                                (conj {:e sid :a "session/summary" :v (str (or (get sess "summary") "")) :t tx :added true}))))
                        [] (or sessions []))
        i-facts (reduce (fn [acc m]
                          (let [mid (str "inbox/" (or (get m "id") ""))]
                            (-> acc
                                (conj {:e mid :a "inbox/from" :v (str (or (get m "from") "")) :t tx :added true})
                                (conj {:e mid :a "inbox/title" :v (str (or (get m "title") "")) :t tx :added true}))))
                        [] (or inbox []))
        user-facts (vec (filter (fn [f]
                                  (let [fe (str (or (:e f) (get f "e") ""))]
                                    (and (not (starts-with? fe "session/"))
                                         (not (starts-with? fe "inbox/")))))
                                (:datoms @*device-state*)))]
    (swap! *device-state* assoc
           :datom-tx tx
           :datoms (into user-facts (into s-facts i-facts)))
    (save-datoms!)
    (count (:datoms @*device-state*))))

;; --- Hot-Loaded init.ec DSL (runs user config on-device!) ---

(defn def-prompt! [id opts]
  (let [k (str id)]
    (swap! *device-state* assoc-in [:prompts k]
           {:id k
            :label (str (or (:label opts) k))
            :template (str (or (:template opts) ""))
            :submit (if (nil? (:submit opts)) true (boolean (:submit opts)))})
    k))

(defn def-mobile-rule! [id opts]
  (let [k (str id)]
    (swap! *device-state* update :mobile-rules
           (fn [rs]
             (conj (vec (filter #(not= (:id %) k) rs))
                   {:id k
                    :match (safe-lower (or (:match opts) ""))
                    :haptic (str (or (:haptic opts) "blocked"))
                    :biometric (boolean (:biometric opts))
                    :route (str (or (:route opts) ""))})))
    k))

(defn def-theme! [t]
  (swap! *device-state* assoc :theme (str t))
  (str "theme -> " t))

(defn set-theme! [t] (def-theme! t))

(defn prompts [] (vals (:prompts @*device-state*)))
(defn rules [] (:mobile-rules @*device-state*))

(defn apply-init-ec! [src]
  (let [s (str (or src ""))]
    (when (> (count s) 0)
      (let [p (init-cache-file)]
        (when p (try (ec.io.fs/write p s) (catch _ nil))))
      (try
        (ec.sys/eval-string s)
        (swap! *device-state* assoc :init-loaded true :init-hash (str (count s)))
        {:ok true :prompts (count (:prompts @*device-state*)) :rules (count (:mobile-rules @*device-state*))}
        (catch e
          {:ok false :error (str e)})))))

;; --- On-Device Triage Classifier & Privacy/Biometric Firewall ---

(def *destructive-keywords*
  ["rm -rf" "rm -fr" "drop table" "drop database" "force push" "push --force"
   "push -f" "reset --hard" "deploy" "production" "delete all" "truncate"
   "reboot" "shutdown" "wipe" "format"])

(defn classify-local
  "Classify a voice transcript, shared text, or command on-device in <1ms."
  [text]
  (let [raw (str (or text ""))
        low (safe-lower raw)
        destructive? (some #(str-has? low %) *destructive-keywords*)
        urgent? (or (str-has? low "urgent") (str-has? low "broken") (str-has? low "crash")
                    (str-has? low "down") (str-has? low "error") (str-has? low "panic"))
        url? (or (starts-with? low "http://") (starts-with? low "https://"))
        ;; Match against cached sessions by title or project
        sess (:last-sessions @*device-state*)
        matched-sess (first (filter (fn [s]
                                      (let [t (safe-lower (get s "title"))
                                            p (safe-lower (get s "project"))]
                                        (or (and (> (count p) 2) (str-has? low p))
                                            (and (> (count t) 3) (str-has? low t)))))
                                    sess))
        ;; Match user-defined mobile rules from init.ec
        matched-rule (first (filter (fn [r]
                                      (let [m (:match r)]
                                        (and (> (count m) 0) (str-has? low m))))
                                    (:mobile-rules @*device-state*)))
        bio? (or (boolean destructive?) (boolean (:biometric matched-rule)))
        haptic (cond
                 (:haptic matched-rule) (:haptic matched-rule)
                 destructive? "urgent"
                 urgent? "blocked"
                 :else "approve")
        route (cond
                (and matched-rule (> (count (:route matched-rule)) 0)) (:route matched-rule)
                matched-sess (str "session:" (get matched-sess "id"))
                url? "team-machine"
                :else "copilot")]
    {:text raw
     :requires_biometric bio?
     :urgent (boolean (or urgent? destructive?))
     :is_url (boolean url?)
     :haptic haptic
     :route route
     :matched_session (when matched-sess (get matched-sess "id"))
     :matched_title (when matched-sess (get matched-sess "title"))
     :rule (when matched-rule (:id matched-rule))}))

;; --- On-Device .ec.org Executable Notebook Cell Evaluator ---

(defn eval-org-cell [code]
  (swap! *device-state* update :eval-count inc)
  (let [t0 (now-ms)]
    (try
      (let [res (ec.sys/eval-string (str (or code "")))]
        {:ok true :result (str res) :runtime "enchant-native/android" :ms (- (now-ms) t0)})
      (catch e
        {:ok false :error (str e) :runtime "enchant-native/android" :ms (- (now-ms) t0)}))))

;; --- Core Status, Help & REPL ---

(defn help []
  (str "Loomux On-Device Enchant Peer Node (libenchant_android.so)\n"
       "Try:\n"
       "  (loomux.mobile/status)                    ;; live device + Datom stats\n"
       "  (loomux.mobile/datom-q {:a \"session/state\"}) ;; query local Datoms offline\n"
       "  (loomux.mobile/datom-assert! \"note/1\" \"note/body\" \"Ship v2\")\n"
       "  (loomux.mobile/classify-local \"deploy to prod\")\n"
       "  (loomux.mobile/prompts)                   ;; hot-loaded init.ec prompts\n"
       "  (loomux.mobile/sessions)                  ;; cached sessions offline\n"
       "  (loomux.mobile/inbox)                     ;; cached Station inbox offline\n"
       "  (loomux.mobile/queue)                     ;; offline action queue"))

(defn status []
  (let [s @*device-state*]
    {:runtime "enchant-native/android"
     :evals (:eval-count s)
     :server (:server-url s)
     :theme (:theme s)
     :cached_sessions (count (:last-sessions s))
     :cached_inbox (count (:last-inbox s))
     :offline_queue (count (:offline-queue s))
     :datom_count (count (:datoms s))
     :datom_tx (:datom-tx s)
     :pending_txs (count (:pending-txs s))
     :init_loaded (:init-loaded s)
     :prompts_count (count (:prompts s))
     :rules_count (count (:mobile-rules s))}))

(defn sessions [] (:last-sessions @*device-state*))
(defn inbox [] (:last-inbox @*device-state*))
(defn queue [] (:offline-queue @*device-state*))
(defn enqueue! [payload-str]
  (swap! *device-state* update :offline-queue conj (str payload-str))
  (save-datoms!)
  (count (:offline-queue @*device-state*)))
(defn clear-queue! []
  (swap! *device-state* assoc :offline-queue [])
  (save-datoms!)
  :ok)

(defn eval-repl-str [code]
  (swap! *device-state* update :eval-count inc)
  (let [trimmed (trim (str code))]
    (cond
      (or (= trimmed "") (= trimmed ":help") (= trimmed "help"))
      (help)

      (= trimmed ":status")
      (pr-str (status))

      (= trimmed ":datoms")
      (pr-str (:datoms @*device-state*))

      :else
      (try
        (str (ec.sys/eval-string trimmed))
        (catch e
          (str "error: " e))))))

(defn handle-android-event! [tag payload]
  (cond
    (= tag "init_dir")
    (do (swap! *device-state* assoc :files-dir (str payload))
        (load-datoms!)
        (let [ic (init-cache-file)]
          (when ic
            (try
              (let [src (ec.io.fs/read ic)]
                (when (and (string? src) (> (count src) 0))
                  (apply-init-ec! src)))
              (catch _ nil)))))

    (= tag "repl")
    (let [req (try (ec.data.codec.json/decode (str payload)) (catch _ {}))
          rid (str (or (get req "id") "0"))
          code (str (or (get req "code") ""))
          out (eval-repl-str code)]
      (ec.android/set-root "repl_result" (ec.data.codec.json/encode {:id rid :result out})))

    (= tag "eval_cell")
    (let [req (try (ec.data.codec.json/decode (str payload)) (catch _ {}))
          rid (str (or (get req "id") "0"))
          code (str (or (get req "code") ""))
          res (eval-org-cell code)]
      (ec.android/set-root "repl_result" (ec.data.codec.json/encode {:id rid :result (ec.data.codec.json/encode res)})))

    (= tag "classify")
    (let [req (try (ec.data.codec.json/decode (str payload)) (catch _ {}))
          rid (str (or (get req "id") "0"))
          text (str (or (get req "text") ""))
          res (classify-local text)]
      (ec.android/set-root "repl_result" (ec.data.codec.json/encode {:id rid :result (ec.data.codec.json/encode res)})))

    (= tag "sync_init")
    (let [res (apply-init-ec! (str payload))]
      (ec.android/set-root "init_sync" (ec.data.codec.json/encode res)))

    (= tag "sync")
    (let [st (try (ec.data.codec.json/decode (str payload)) (catch _ {}))
          ss (or (get st "sessions") [])
          ib (or (get st "inbox") [])]
      (swap! *device-state* assoc
             :server-url (str (or (get st "url") (:server-url @*device-state*)))
             :last-sessions ss
             :last-inbox ib)
      (datom-ingest-sync! ss ib)
      (ec.android/set-root "status_snap" (ec.data.codec.json/encode (status))))

    (= tag "datom_assert")
    (let [req (try (ec.data.codec.json/decode (str payload)) (catch _ {}))
          e (get req "e")
          a (get req "a")
          v (get req "v")]
      (when (and e a) (datom-assert! e a v true)))

    (= tag "drain_datoms")
    (let [rid (str (or payload "0"))
          txs (datom-drain-txs!)]
      (ec.android/set-root "repl_result" (ec.data.codec.json/encode {:id rid :result (ec.data.codec.json/encode txs)})))

    (= tag "theme")
    (swap! *device-state* assoc :theme (str payload))

    (= tag "enqueue")
    (do (enqueue! payload)
        (ec.android/set-root "offline_queue_size" (str (count (:offline-queue @*device-state*)))))

    (= tag "drain_queue")
    (let [q (:offline-queue @*device-state*)]
      (swap! *device-state* assoc :offline-queue [])
      (save-datoms!)
      (ec.android/set-root "offline_queue_size" "0")
      (ec.android/set-root "offline_queue_drain" (ec.data.codec.json/encode q)))

    :else nil))

(defn event-loop! []
  (ec.runtime.process/register :android_events (ec.runtime.process/self))
  (ec.android/set-root "boot" (ec.data.codec.json/encode {:ok true :runtime "enchant-native/android" :version "2.0.0"}))
  (loop []
    (let [msg (receive [m m])]
      (when (and (tuple? msg) (>= (count msg) 3) (= (elem msg 0) :android))
        (try
          (handle-android-event! (str (elem msg 1)) (elem msg 2))
          (catch _ nil))))
    (recur)))

(ns android.app)
(defn start! [_app-ns]
  (spawn (fn [] (loomux.mobile/event-loop!)))
  :ok)
