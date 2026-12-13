(ns stellar.workspace
  (:require [stellar.core :as mux]))

(def configure! mux/configure!)
(def command! mux/def-command!)
(def hook! mux/def-hook!)
(def card! mux/def-work-card!)
(def notify! mux/notify!)
(def mobile-forms! mux/mobile-forms!)
(def current-user-name mux/current-user-name)
(def user-uid-map mux/user-uid-map)

(def tune! mux/tune!)
(def at mux/prism-at)
