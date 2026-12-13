;; The directory is the recovery boundary. An unreadable ledger may contain a
;; revocation or a launch, so never replay a partial prefix as a queued job.
(ns stellar.core.execution
  (:require [stellar.core.org-jobs :as oj]))

(defn- read-file [file] (when (ec.io.fs/file? file) (ec.io.fs/read file)))

(defn read-facts [dir]
  (let [txt (ec.io.fs/read (str dir "/facts.jsonl"))]
    (when (and (seq txt) (not (ends-with? txt "\n"))) (throw "Torn event"))
    (reduce (fn [facts line]
              (if (= "" line) facts
                (let [event (ec.data.codec.json/decode line)]
                  (when-not (and (map? event) (string? (get event "a")) (contains? event "v")
                                 (= (inc (count facts)) (get event "seq" (inc (count facts)))))
                    (throw "Invalid event"))
                  (conj facts event)))) [] (String/split txt "\n"))))

(defn append! [r event]
  (when (:history-error r) (throw (:history-error r)))
  (let [e (assoc event "seq" (inc (count (:facts r))))
        facts (conj (vec (:facts r)) e)]
    (ec.io.fs/append (str (:dir r) "/facts.jsonl") (str (ec.data.codec.json/encode e) "\n"))
    (assoc r :facts facts :state (oj/run-state facts))))

(defn read-run [dir]
  (when-let [txt (read-file (str dir "/run.json"))]
    (let [m (try (ec.data.codec.json/decode txt) (catch _ nil))]
      (when (map? m)
        (let [result (try {:facts (read-facts dir)} (catch _ {:error "Incomplete run history"}))
              facts (:facts result)]
          {:id (str (get m "job") "/" (last (String/split dir "/")))
           :dir dir
           :job (get m "job") :key (let [key (get m "key") sha (get-in m ["vars" "head_sha"])]
                               ;; Older PR keys stored only seven digits. Keep manual keys distinct.
                               (if (and (string? sha) (> (count sha) 7)
                                        (ends-with? key (str "@" (subs sha 0 7))))
                                 (str (subs key 0 (- (count key) 7)) sha) key)) :title (get m "title")
           :priority (get m "priority") :tags (vec (or (get m "tags") []))
           :admission (get m "admission") :revision (get m "revision") :created (get m "created")
           :vars (or (get m "vars") {}) :source (get m "source")
           :worktree (get m "worktree") :mirror (get m "mirror")
           :facts facts :history-error (:error result)
           :state (if (:error result) "BLOCKED" (oj/run-state facts))})))))

(defn plan
  "Round-robin eligible queues. Oldest dispatch first, priority within a job.
   Active attempts consume both the profile and job budgets after restart."
  [runs limits capacity]
  (let [active (filter #(= "RUNNING" (:state %)) runs)
        busy (frequencies (map :job active))
        free (max 0 (- capacity (count active)))
        last-start (reduce (fn [m r]
                             (let [at (oj/fact-value (:facts r) "started")]
                               (if at (assoc m (:job r) (max at (get m (:job r) 0))) m))) {} runs)
        by-job (group-by :job (filter #(= "QUEUED" (:state %)) runs))
        eligible (mapcat
                   (fn [[job queue]]
                     (let [room (max 0 (- (get limits job 0) (get busy job 0)))]
                       (map-indexed (fn [i r] [[i (get last-start job 0) job] r])
                         (take room (sort-by (fn [r] [(or (:priority r) "B") (:created r) (:id r)]) queue)))))
                   by-job)]
    (mapv second (take free (sort-by first eligible)))))

(defn reconcile
  "Only the active attempt may settle a run. An uncertain write needs inspection."
  [r evidence]
  (when (and (= "RUNNING" (:state r)) (:attempt evidence)
             (= (oj/fact-value (:facts r) "attempt") (:attempt evidence)))
    (cond
      (:receipt evidence) "PUBLISHED"
      (and (:reserved evidence) (or (:exit evidence) (:expired evidence))) "BLOCKED"
      (some? (:exit evidence)) (if (and (= "0" (:exit evidence)) (:ready evidence)) "REVIEW" "FAILED")
      (:expired evidence) "BLOCKED"
      :else nil)))
