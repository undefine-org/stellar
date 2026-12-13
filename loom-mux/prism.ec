;; Owner-only appearance changes. No code from the assistant is evaluated.
(ns stellar.core.prism
  (:require [clojure.string :as str]
            [ec.data.history :as image]
            [ec.dev.live.repl.core :as repl]))

(def projects (atom {}))
(defonce journal (atom nil))
(def fields [:theme :rail :projects :sessions])
(def choices {:theme #{"dark" "light"}
              :projects #{:name :created :urgency}
              :sessions #{:created :opened :urgency}})
(def help-text "Try ‘light theme’, ‘rail 32’, ‘projects by name’, ‘oldest sessions first’ or ‘urgent first’. Then apply, undo, restore <tx> or save.")
(defn validate [patch]
  (when-not (and (map? patch) (seq patch)
                 (every? (fn [[k v]]
                           (if (= k :rail)
                             (or (= v :auto) (and (int? v) (<= 18 v 80)))
                             (contains? (get choices k #{}) v))) patch))
    (throw "Use theme dark/light, rail 18–80 or auto, projects name/created/urgency, sessions opened/created/urgency."))
  patch)

(defn suggest [request]
  (let [s (str/lower-case (str/trim request))
        has (fn [pattern] (boolean (re-find pattern s)))
        width (second (re-find #"(?:rail|sidebar|column|width)\D{0,20}([0-9]+)" s))
        project (has #"project")
        session (has #"session|tab")
        urgent (has #"urgen|attention|needs me|blocked")
        recent (has #"newest|recent|created")
        proposal (cond-> {}
                   (has #"\blight\b") (assoc :theme "light")
                   (has #"\bdark\b") (assoc :theme "dark")
                   (has #"focus mode|compact") (assoc :rail 22 :sessions :urgency)
                   (has #"wide sidebar|wide rail") (assoc :rail 42)
                   (has #"auto.*(rail|sidebar)|(rail|sidebar).*auto") (assoc :rail :auto)
                   width (assoc :rail (if (re-matches #"[1-9][0-9]?" width) (read-string width) -1))
                   (and urgent (or session (not project))) (assoc :sessions :urgency)
                   (and urgent (or project (not session))) (assoc :projects :urgency)
                   (and recent (or project (not session))) (assoc :projects :created)
                   (and recent (or session (not project))) (assoc :sessions :created)
                   (has #"oldest|opened") (assoc :sessions :opened)
                   (and project (has #"name|alphabet")) (assoc :projects :name))]
    (when (and (has #"\blight\b") (has #"\bdark\b")) (throw "Choose one theme, light or dark."))
    (when (or (has #"\b(not|never|don.t|without)\b") (empty? proposal)) (throw help-text))
    (validate proposal)))

(defn from-json [m]
  (when-not (and (map? m) (every? #{"projects" "sessions" "theme" "rail"} (keys m)))
    (throw "Prism accepts display settings only."))
  (validate
    (into {} (map (fn [[k v]]
                    [(keyword k) (cond (= k "theme") v
                                       (and (= k "rail") (int? v)) v
                                       (and (string? v) (< (count v) 15)) (keyword v)
                                       :else nil)]) m))))

(defn literals [prefs]
  (into {} (remove (fn [[k v]] (and (contains? #{:projects :sessions} k) (= :custom v))) prefs)))

(defn live-values [old prefs]
  (doseq [k [:projects :sessions]]
    (when (not= (= :custom (get old k)) (= :custom (get prefs k)))
      (throw "This order is a function. Change it in your init file.")))
  (validate (literals prefs))
  prefs)

(defn form [prefs] (str "(stellar.core/tune! " (pr-str (literals prefs)) ")"))
(defn stamp [] (ec.lang.time/unix-now :millisecond))
(defn revision [] (image/latest-tx (:image @journal)))
(defn live [] (get-in (image/current-world (:image @journal)) [:desk :live]))
(defn ticket [] (str (:boot @journal) "/" (revision)))
(defn record! [kind prefs]
  (let [at (max (stamp) (inc (or (:at (peek (:events @journal))) 0)))
        key (case kind :preview :proposal :save :saved :live)
        tx (image/transact (:image @journal) (if (= key :live) [[:add :desk key prefs] [:retract :desk :proposal]] [[:add :desk key prefs]]) [at 9007199254740991])
        event {:kind kind :at at :tx (:tx-id tx) :values prefs :code (form prefs)}]
    (swap! journal (fn [j] (-> j (assoc :image (:image tx) :pending nil)
                                (update :events conj event))))
    event))

(defn render [prefs]
  (str "#+title: Stellar preferences · managed by Prism\n\n"
       "#+begin_src enchant\n(ns prism.preferences)\n(def settings " (pr-str prefs) ")\n#+end_src\n"))

(defn file-text [path] (when (and path (ec.io.fs/file? path)) (ec.io.fs/read path)))

(defn read-settings [text]
  ;; Only the four typed literals are accepted. Do not load or evaluate the file.
  (let [line (nth (str/split-lines text) 4 "")
        m (second (re-matches #"\(def settings (\{[a-zA-Z0-9 :,\x22]+\})\)" line))]
    (when-not (and m (< (count m) 256)) (throw "Unrecognized Prism file. Kept your init settings."))
    (let [prefs (validate (read-string m))]
      (when-not (and (= (count fields) (count prefs)) (= text (render prefs)))
        (throw "Prism file changed. Kept your init settings."))
      prefs)))

(defn refresh! [current install]
  (let [path (:path @journal)]
    (swap! journal dissoc :warning :stored :expected)
    (record! :init current)
    (when path
      (try
        (when-let [text (file-text path)]
          (let [prefs (read-settings text)]
            (install prefs)
            (swap! journal assoc :expected text :stored prefs)
            (record! :load prefs)))
        (catch e (swap! journal assoc :warning (str e)))))))

(defn begin! [boot path current install]
  (reset! journal {:boot boot :path path :events [] :undo [] :image (image/new-image)})
  (refresh! current install))

(defn save! []
  (let [{:keys [path expected warning]} @journal
        _ (when (not= (live) (literals (live))) (throw "Custom sort functions stay in your init. Live changes only."))
        prefs (validate (live))
        text (render prefs)]
    (when-not path (throw "This profile is temporary. Save is disabled."))
    (when warning (throw warning))
    (when-not (= expected (file-text path)) (throw "Preferences changed on disk. Reload before saving."))
    (let [script "set -eu
umask 077
file=$1
mkdir -p -- \"$2\"
exec 9>\"$file.lock\"
flock -x 9
if [ -e \"$file\" ] || [ -L \"$file\" ]; then
  [ -n \"$3\" ] && [ -f \"$file\" ] && [ ! -L \"$file\" ] || exit 1
  [ \"$(cat -- \"$file\"; printf .)\" = \"$3.\" ] || exit 1
else
  [ -z \"$3\" ] || exit 1
fi
tmp=$(mktemp \"$file.XXXXXXXX\")
trap 'rm -f -- \"$tmp\"' EXIT
printf %s \"$4\" >\"$tmp\"
mv -T -- \"$tmp\" \"$file\""
          [_ rc] (ec.sys/cmd "bash" ["-c" script "prism" path
                           (subs path 0 (- (count path) (count "/preferences.ec.org"))) (or expected "") text])]
      (when-not (= rc 0) (throw "Could not save preferences safely. Check the file and reload.")))
    (swap! journal assoc :expected text :stored prefs)
    (record! :save prefs)))

(defn observe! [current]
  (when (not= (live) current)
    (swap! journal update :undo conj (live))
    (record! :external current)))

(defn apply! [kind prefs install]
  (live-values (live) prefs)
  (let [old (live)]
    (install prefs)
    (if (= kind :undo) (swap! journal update :undo pop)
        (when-not (= old prefs) (swap! journal update :undo conj old)))
    (record! kind prefs)))

(defn snapshot []
  (let [j @journal]
    {:ok true :ticket (ticket) :tx (revision) :live (live) :code (form (live)) :pending (:pending j)
     :saved (:stored j) :path (:path j) :warning (:warning j) :undo (boolean (seq (:undo j)))
     :history (vec (take 32 (reverse (:events j))))}))

(defn number! [s]
  (if (and (string? s) (re-matches #"(0|[1-9][0-9]{0,15})" s)) (read-string s)
      (throw "Expected a non-negative transaction or timestamp.")))

(defn dispatch! [args current install]
  (try
    (observe! current)
    (let [[op value instant] args
          _ (when (and (= op "set") instant (not= instant (ticket))) (throw "Stale preview. Refresh the workspace."))
          j @journal
          proposal (:pending j)]
      (case (or op "show")
        "show" (snapshot)
        "help" (assoc (snapshot) :help help-text)
        "doc" (let [sym (symbol (or value "stellar.core.prism/dispatch!"))]
                {:ok true :doc (select-keys (repl/doc sym) [:qname :exists? :doc :arglists])})
        "at" (let [basis (number! value)
                   valid (if instant (number! instant) 9007199254740990)
                   world (image/world-at (:image j) basis valid)]
               {:ok true :basis basis :at valid :world (:desk world)})
        (do
          (when (and (contains? #{"apply" "discard" "undo" "save" "restore"} op)
                     (not= (if (= op "restore") instant value) (ticket)))
            (throw "Workspace changed. Refresh the proposal before continuing."))
          (case op
            "apply" (if proposal (apply! :apply (:values proposal) install) (throw "Nothing to apply."))
            "discard" (if proposal (record! :discard current) (throw "No preview to discard."))
            "save" (if proposal (throw "Apply or discard the preview first.") (save!))
            "undo" (if-let [old (peek (:undo j))] (apply! :undo old install) (throw "No earlier live setting."))
            "restore" (let [basis (number! value)
                            old (get-in (image/current-world (image/branch-from (:image j) basis)) [:desk :live])]
                        (when-not old (throw "No live settings at that revision."))
                        (apply! :restore old install))
            (let [patch (case op
                          "set" (from-json (ec.data.codec.json/decode value))
                          "ask" (do (when (and instant (re-matches #"[^ ]+/[0-9]+" instant) (not= instant (ticket))) (throw "Workspace changed.")) (suggest (if (= instant (ticket)) value (str/join " " (rest args)))))
                          (throw help-text))
                  next (live-values current (merge current patch))
                  branch (image/branch-from (:image j) (revision))
                  trial (:image (image/transact-memory branch [[:add :desk :live next]]))
                  candidate (get-in (image/current-world trial) [:desk :live])]
              (swap! journal assoc :pending (record! :preview candidate))))
          (snapshot))))
    (catch e {:ok false :error (str e)})))
