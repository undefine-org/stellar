;; Pure-Enchant Scenario DSL & Evidence Runner (modeled after scenario / shared-world)
;;
;; Actors act via (s/does actor action), observe via (s/sees actor pred claim),
;; record checkpoints via (s/witness actor f key), and prove refusals via
;; (s/refused actor action claim).

(ns stellar.test.scenario)

(defn scenario [title actors steps]
  {:kind :scenario
   :title title
   :actors (or actors {})
   :steps (vec steps)})

(defn does [actor action]
  {:kind :does :actor actor :action action})

(defn sees [actor pred claim]
  {:kind :sees :actor actor :pred pred :claim claim})

(defn witness [actor f key]
  {:kind :witness :actor actor :fn f :key key})

(defn refused [actor action claim]
  {:kind :refused :actor actor :action action :claim claim})

(defn wait-ms [ms]
  {:kind :sleep :ms ms})

(defn run-world [story world]
  (let [act-fn (:act world)
        proj-fn (:project world)
        cleanup-fn (:cleanup world)
        ctx-atom (atom {:witnesses {} :last nil :history []})]
    (try
      (let [res
            (reduce
              (fn [acc step]
                (let [k (:kind step)]
                  (cond
                    (= k :sleep)
                    (do (if-let [wait (:wait-ms world)]
                          (wait (:ms step))
                          (ec.runtime.process/sleep (:ms step)))
                        (update acc :steps conj {:kind :sleep :ms (:ms step)}))

                    (= k :does)
                    (let [out (try
                                {:ok true :value (act-fn (:actor step) (:action step) @ctx-atom)}
                                (catch e {:ok false :error (str e)}))]
                      (swap! ctx-atom (fn [c] (-> c (assoc :last (:value out))
                                                    (update :history conj {:actor (:actor step) :action (:action step) :out out}))))
                      (if (:ok out)
                        (update acc :steps conj {:kind :does :actor (:actor step) :action (:action step) :ok true})
                        (-> acc
                            (assoc :ok false)
                            (update :steps conj {:kind :does :actor (:actor step) :action (:action step) :ok false :error (:error out)})
                            (update :verdicts conj {:claim (str "action " (:action step) " succeeds")
                                                    :actor (:actor step)
                                                    :verdict :refuted
                                                    :error (:error out)}))))

                    (= k :witness)
                    (let [proj (proj-fn (:actor step) @ctx-atom)
                          val ((:fn step) proj @ctx-atom)]
                      (swap! ctx-atom assoc-in [:witnesses (:key step)] val)
                      (update acc :steps conj {:kind :witness :actor (:actor step) :key (:key step) :value val}))

                    (= k :sees)
                    (let [proj (proj-fn (:actor step) @ctx-atom)
                          passed? (try (boolean ((:pred step) proj @ctx-atom))
                                       (catch _ false))
                          v {:claim (:claim step)
                             :actor (:actor step)
                             :verdict (if passed? :proven :refuted)}]
                      (-> acc
                          (assoc :ok (and (:ok acc) passed?))
                          (update :steps conj (assoc v :kind :sees))
                          (update :verdicts conj v)))

                    (= k :refused)
                    (let [out (try
                                (let [r (act-fn (:actor step) (:action step) @ctx-atom)]
                                  (if (and (map? r) (or (= (get r "ok") false) (some? (get r "error")) (= true (get-in r ["result" "isError"]))))
                                    {:refused true :result r}
                                    {:refused false :result r}))
                                (catch e {:refused true :error (str e)}))
                          passed? (boolean (:refused out))
                          v {:claim (:claim step)
                             :actor (:actor step)
                             :verdict (if passed? :proven :refuted)}]
                      (-> acc
                          (assoc :ok (and (:ok acc) passed?))
                          (update :steps conj (assoc v :kind :refused))
                          (update :verdicts conj v)))

                    :else acc)))
              {:ok true :title (:title story) :steps [] :verdicts []}
              (:steps story))]
        res)
      (finally
        (when (fn? cleanup-fn)
          (try (cleanup-fn) (catch _ nil)))))))

(defn report-result! [result]
  (let [ok? (:ok result)
        verdicts (:verdicts result)
        proven (count (filter #(= (:verdict %) :proven) verdicts))
        total (count verdicts)]
    (println (str (if ok? "[PASS] " "[FAIL] ") (:title result) " (" proven "/" total " claims proven)"))
    (doseq [v verdicts]
      (when (= (:verdict v) :refuted)
        (println (str "       ✗ [" (name (or (:actor v) :world)) "] " (:claim v)
                      (if (:error v) (str " — " (:error v)) "")))))
    ok?))
