(ns stellar.outcome.model (:require [stellar.core.harness :as harness]))
(let [reply (harness/ask-json! (harness/default-provider {:max-tokens 3500})
                                (ec.io.fs/read (first *command-line-args*)))]
  (when-not (:ok reply) (throw "No structured reply. Check the configured local model."))
  (println (ec.data.codec.json/encode (:ok reply))))
