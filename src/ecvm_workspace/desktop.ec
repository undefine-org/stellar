;; Stellar desktop starts one isolated Build session per viewer.
(ns desktop (:require [ecvm.workspace :as c] [clojure.string :as str]))
(defn package [spec]
  (let [[_ name app] (re-matches #"([a-zA-Z0-9_][a-zA-Z0-9_.+-]*)(?:=([a-zA-Z0-9_][a-zA-Z0-9_.+-]*))?" spec)]
    (when-not name (throw "Expected PACKAGE or PACKAGE=EXECUTABLE"))
    [name (if (str/blank? app) name app)]))

(let [specs (mapv package *command-line-args*)
      apps (mapv second specs)
      single (and (ec.sys/env "LOOMUX_GUEST_VIEW") (= 1 (count apps)))
      base (get (c/api {:op "config"}) "packages" [])
      packages (into (into base (map first specs)) (if single ["wlr-randr"] []))
      id (first (c/api {:op "launch" :desktop "labwc" :packages packages}))]
  (c/wait-for 600
    (fn []
      (let [r (first (c/api {:op "list"}))]
        (when (= "failed" (get r "state")) (throw (get r "output")))
        (= "ready" (get r "state")))))
  (when single (c/api {:op "exec" :id id :cmd "touch /tmp/ecvm-single"}))
  (c/api {:op "desktop" :id id})
  (when single
    (c/api {:op "exec" :id id :cmd "WAYLAND_DISPLAY=wayland-0 XDG_RUNTIME_DIR=/run wlr-randr --output HEADLESS-1 --custom-mode 900x1200"}))
  (doseq [app apps] (c/api {:op "app" :id id :app app}))
  (let [[url key] (c/endpoint)
        title (str "Build  ·  " (if (seq apps) (str/join ", " apps) "ECVM"))
        dir (ec.sys/env "ECVM_SESSION")]
    (ec.io.fs/write (str dir ".viewer") (ec.data.codec.json/encode [url key id title]))
    (ec.io.fs/write (str dir ".html") (str "<script>location.replace(" (ec.data.codec.json/encode (str url "#" key "/" id)) ")</script>")))
  (println "Guest ready" id (str/join ", " apps)))
