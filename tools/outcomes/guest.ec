(ns stellar.outcome.guest
  (:require [ecvm.workspace :as vm]))

(let [[path target] *command-line-args*
      request (ec.data.codec.json/decode (ec.io.fs/read path))
      ids (vm/api request)
      id (first ids)]
  (try
    (assert (= 1 (count ids)))
    (let [result (vm/wait-for 600
                   (fn []
                     (let [row (first (filter #(= id (get % "id")) (vm/api {:op "list"})))]
                       (case (get row "state")
                         "ready" row
                         "failed" (throw "ECVM launch failed")
                         nil))))]
      (ec.io.fs/write target (ec.data.codec.json/encode
                               (select-keys result ["id" "exit" "output" "ms"]))))
    (finally
      (doseq [lease ids] (vm/api {:op "kill" :id lease})))))
