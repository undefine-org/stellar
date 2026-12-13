(ns stellar.project (:require [stellar.core.prism :as prism]))

(def registry prism/projects)

(defn register!
  "Grant a local project bounded offline checks. Each workflow is selected by ID.
   The owner config supplies commands, never the checked out project guide."
  [id spec]
  (when-not (and (keyword? id) (map? spec) (string? (:root spec))
                 (starts-with? (:root spec) "/")
                 (map? (:workflows spec)) (seq (:workflows spec))
                 (every? keyword? (keys (:workflows spec))))
    (throw "Use a project keyword, absolute root and named workflows."))
  (swap! registry assoc id spec)
  id)

(defn projects [] @registry)
