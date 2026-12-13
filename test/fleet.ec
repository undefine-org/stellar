(ns fleet (:require [stellar.core.execution :as ex]))
(def root (ec.sys/env "FLEET_ROOT"))
(def limits {"a" 1 "b" 3 "c" 5 "d" 8})
(defn event [r k v] (ex/append! r {"t" 1 "a" k "v" v}))
(defn make-run [i]
  (let [dir (str root "/" i) job (nth ["a" "b" "c" "d"] (mod i 4))]
    (ec.io.fs/mkdir-p dir)
    (ec.io.fs/write (str dir "/run.json") (ec.data.codec.json/encode {:job job :key (str i) :created i}))
    (ec.io.fs/write (str dir "/facts.jsonl") "")
    (event (ex/read-run dir) "state" "QUEUED")))
(defn launch [r round]
  (-> r (event "attempt" (str round "-" (:id r))) (event "started" round) (event "state" "RUNNING")))
(defn finish [r]
  (let [token (get (second (:facts r)) "v")
        result (fn [e] (ex/reconcile r (merge {:attempt token} e)))
        evidence {:ready true :exit "0"}]
    (assert (= nil (result (assoc evidence :attempt "late"))))
    (assert (= "BLOCKED" (result {:expired true})))
    (assert (= "BLOCKED" (result {:reserved true :exit "1"})))
    (assert (= "PUBLISHED" (result {:receipt "url"})))
    (assert (= "REVIEW" (result evidence)))
    (let [done (event r "state" (result evidence))]
      (assert (= nil (ex/reconcile done (assoc evidence :attempt token))))
      done)))

(doseq [n [20 100 500]]
  (loop [rows (mapv make-run (range n)) round 1 done #{}]
    (let [batch (ex/plan rows limits 10)
          freq (frequencies (map :job batch))]
      (assert (<= (count batch) 10))
      (doseq [[id k] freq] (assert (<= k (get limits id))))
      (if (empty? batch)
        (do (assert (= n (count done)))
            (println "PASS" n "attempts in" (dec round) "rounds"))
        (let [ids (set (map :id batch))
              _ (assert (= (count ids) (count batch)))
              _ (assert (every? #(not (contains? done %)) ids))
              _ (assert (= (set (keys freq)) (set (map :job (filter #(= "QUEUED" (:state %)) rows)))))
              active (mapv #(if (contains? ids (:id %)) (launch % round) %) rows)
              restored (mapv #(if (contains? ids (:id %)) (ex/read-run (:dir %)) %) active)]
          (assert (= active restored))
          (assert (empty? (ex/plan restored limits 10)))
          (recur (mapv #(if (contains? ids (:id %)) (finish %) %) restored)
                 (inc round) (into done ids)))))))
