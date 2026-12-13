;; Run with EC=/path/to/current/ec test/run-conversation.sh --mem --json
;; No socket or live session. Exercise decoding, activation and pane indexing.
(ns stellar.test.conversation-probe
  (:require [stellar.core.codex-watch :as watch]))

(def payload (ec.data.codec.json/encode {"method" "thread/status/changed"
                              "params" {"threadId" "p" "status" {"type" "active"}}}))
(def frame (ec.data.bytes/from-iolist [129 (ec.str/byte-size payload) payload]))

(fn []
  (let [msg (ec.data.codec.json/decode (str (:payload (first (:frames (watch/decode-frames frame))))))
        model (watch/apply-message {:threads {} :activations [] :wants []} msg 42)
        ids (map-indexed (fn [i id] [i id]) (distinct (into (:wants model) ["p"])))]
    (assert (= [[0 "p"]] (vec ids)))
    (assert (= "working" (get-in model [:threads "p" :state])))))
