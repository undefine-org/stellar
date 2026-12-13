(ns stellar.release-desk
  (:require [ecvm.workspace :as vm]))

(defn capture [ids]
  (let [overlap (atom false)
        rows (vm/wait-for 90
               (fn []
                 (let [rows (vm/api {:op "list"})
                       states (mapv #(get % "state") rows)]
                   (when (some #{"failed"} states) (throw "Worker failed"))
                   (when (and (= 6 (count states)) (every? #{"running"} states)) (reset! overlap true))
                   (when (and (= 6 (count states)) (every? #{"ready"} states)) rows))))]
    (assert @overlap)
    (assert (= 6 (count (set ids))))
    (assert (= ids (mapv #(get % "id") rows)))
    (mapv (fn [row]
            (let [index (get row "index")
                  probe (vm/api {:op "exec" :id (get row "id") :cmd "cat /tmp/worker"})]
              (assert (= 0 (get row "exit")))
              (assert (= (str index "\n") (get probe "output")))
              {:worker index :ready_ms (get row "ms")
               :result (ec.data.codec.json/decode (get row "output"))}))
          rows)))

(let [ids (vm/api {:op "launch" :count 6 :request "release-desk"
                   :task "echo $ECVM_INDEX >/tmp/worker; sleep 3; python3 worker.py" :packages ["coreutils" "python3"]})
      workers (try (capture ids)
                   (finally (doseq [id ids] (vm/api {:op "kill" :id id}))))]
  (assert (empty? (vm/api {:op "list"})))
  (println (ec.data.codec.json/encode {:concurrent 6 :released 6 :workers workers})))
