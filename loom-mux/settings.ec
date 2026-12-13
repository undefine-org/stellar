;; A line-based client for the same owner socket as Alt+x job-settings.
(ns stellar.core.settings (:require [clojure.string :as str]))

(defn plain [text] (str/replace (str (or text "")) #"[\x00-\x1f\x7f-\x9f]" " "))
(defn ask [prompt]
  (println prompt)
  (let [line (ec.io/read-line)] (if (string? line) (str/trim line) "q")))
(defn choose [items]
  (doseq [[i label] (map-indexed vector items)] (println (str (inc i) "  " (plain label))))
  (let [key (ask "Enter a number, or press Enter to go back.")]
    (some (fn [i] (when (= key (str (inc i))) i)) (range (count items)))))

(def modes {"draft" "Save drafts only"
            "comments" "Post a review"
            "suggestions" "Post a review with inline suggestions"
            "fixes" "Push one verified fix commit"
            "review-and-fixes" "Post a review with suggestions or push one verified fix commit"})

(defn permission [row revision]
  (let [options (get row "modes")]
    (if (empty? options) (println "This job has no GitHub permissions.")
      (when-let [i (choose (mapv #(get modes %) options))]
        (let [mode (nth options i)]
          (when (or (= mode "draft")
                    (= "yes" (ask (str "Allow real GitHub writes on " (plain (get row "repo")) "? Type yes to confirm."))))
            ["permissions" (get row "id") mode revision]))))))

(defn history [rpc id]
  (let [rows (filterv #(= id (get % "job")) (get (rpc ["runs"]) "runs"))]
    (if (empty? rows) (println "No runs yet.")
      (when-let [i (choose (mapv #(str (get % "state") "   " (get % "title")) rows))]
        (let [detail (rpc ["inspect" (get (nth rows i) "id")])]
          (doseq [e (get detail "events")]
            (println (plain (str (get e "a") "   " (get e "v") " " (get e "reason" "")))))
          (doseq [line (str/split-lines (or (get detail "report") ""))] (println (plain line))))))))

(defn run! [rpc]
  (loop [index 0]
    (let [snapshot (rpc ["settings"])
          jobs (get snapshot "jobs")
          slot (if (seq jobs) (mod (+ index (count jobs)) (count jobs)) 0)
          row (nth jobs slot nil)
          id (get row "id")
          rev (get snapshot "revision")]
      (if-not (get snapshot "ok")
        (println (plain (get snapshot "error" "Start Stellar and install an agenda in init first.")))
        (do
          (println "\nSTELLAR    Jobs")
          (when row
            (println (str (inc slot) "/" (count jobs) "   " (plain (get row "title")) "   " (plain (get row "state"))))
            (println (str "Running " (get row "live") " of " (get row "limit") "   Workspace limit " (get snapshot "capacity")))
            (println (str "Agent  " (plain (get row "agent" "claude")) "   " (plain (get row "runtime" "local"))))
            (when (get row "repo")
              (println (str (plain (get row "repo")) "   " (if (seq (get row "allowed")) (str/join ", " (get row "allowed")) "Draft only"))))
            (when-let [why (get row "blocked")] (println (plain why)))
            (println "j next   k previous   p pause   e enable   l limit   a access   h history"))
          (let [key (ask "n new paused example   u undo   U redo   r refresh   q quit")
                op (get {"p" "pause" "e" "enable" "u" "undo" "U" "redo"} key)
                args (cond
                       (= key "n") ["new" (ask "Name the new example with lowercase letters, numbers or hyphens.") rev]
                       (nil? id) nil
                       (= key "h") (do (history rpc id) nil)
                       (= key "l") ["limit" id (ask "How many runs may be active at once?") rev]
                       (= key "a") (permission row rev)
                       (and (= key "e") (not= "yes" (ask "Enable automatic work for this job? Type yes to confirm."))) nil
                       op [op id rev])
                result (when args (rpc args))]
            (when args (println (if (get result "ok") "Saved." (plain (get result "error")))))
            (when (not= key "q")
              (recur (cond (and (= key "n") (get result "ok")) (count jobs)
                           (= key "j") (inc slot) (= key "k") (dec slot) :else slot)))))))))
