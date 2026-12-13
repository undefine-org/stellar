(ns stellar.test.live-fleet
  (:require [ecvm.workspace :as vm]))

(defn now [] (quot (ec.kvm/now-ns) 1000000))
(defn run-batch [size batch]
  (let [started (now)
        request {:op "launch" :count size :request (str "trial-" batch)
                 :task "test -f task && test -z \"$GITHUB_TOKEN\" && echo worker-$ECVM_INDEX"
                 :packages ["coreutils"]}
        ids (vm/api request)]
    (try
      (assert (= size (count (set ids))))
      (assert (= ids (vm/api request)))
      (let [rows (vm/wait-for 180
                   (fn []
                     (let [rows (vm/api {:op "list"})]
                       (when (some #(= "failed" (get % "state")) rows) (throw "Guest failed"))
                       (when (and (= size (count rows)) (every? #(= "ready" (get % "state")) rows)) rows))))]
        (assert (= (set ids) (set (map #(get % "id") rows))))
        (assert (every? #(= 0 (get % "exit")) rows))
        (assert (= (set (map #(str "worker-" (inc %) "\n") (range size))) (set (map #(get % "output") rows))))
        (when-let [marker (ec.sys/env "STELLAR_TRIAL_READY")]
          (ec.io.fs/write marker (str size))
          (vm/wait-for 120 (fn [] (ec.io.fs/exists? (str marker ".go"))))
          (let [probe (vm/api {:op "exec" :id (first ids) :cmd "echo alive"})]
            (assert (= "alive\n" (get probe "output")))))
        (println (ec.data.codec.json/encode {:batch batch :guests size :elapsed_ms (- (now) started)
                                           :ready_ms (mapv #(get % "ms") rows)})))
      (finally
        (doseq [id ids] (vm/api {:op "kill" :id id}))))
    (assert (empty? (vm/api {:op "list"})))))

(let [[count-text width-text] *command-line-args*
      total (read-string count-text) width (read-string width-text)]
  (assert (and (int? width) (int? total) (<= 1 width 64) (<= 1 total 500)))
  (loop [left total batch 1]
    (when (pos? left)
      (run-batch (min left width) batch)
      (recur (- left width) (inc batch)))))
