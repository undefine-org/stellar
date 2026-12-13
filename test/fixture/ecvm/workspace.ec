(ns ecvm.workspace)
(defn wait-for [_ f] (f))
(defn api [request]
  (case (:op request)
    "launch" ["guest"]
    "kill" true
    "list" [{"id" "guest" "state" "ready" "exit" 0}]
    "exec" (let [data (ec.data.codec.json/decode (ec.io.fs/read "guest.json"))]
             (or (get data (:cmd request)) (throw "Unexpected guest command")))))
