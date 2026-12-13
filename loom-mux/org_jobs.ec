;; Loomux jobs — the org side, as pure functions.
;;
;; A job is written in org, not woven into it:
;;
;;   #+TODO: ACTIVE PAUSED | OFF
;;   * ACTIVE [#A] Review PRs on enchant          :review:
;;     SCHEDULED: <2026-12-12 Sat 06:00 ++1d>     (time trigger, org repeaters)
;;     :PROPERTIES:
;;     :SOURCE:  github-prs                        (host-supplied capability)
;;     :MATCH:   author_association={OWNER\|MEMBER}-draft   (org match syntax)
;;     :END:
;;     The body is the prompt. {{{title}}} and {{{property(REPO)}}} are org macros.
;;
;; Headings carrying a TODO keyword are jobs; other headings are notes. Tags
;; inherit from #+FILETAGS, properties from #+PROPERTY. The document never
;; supplies code, credentials or identity: sources, agents and publishing are
;; named capabilities the host registers (the Ensemble rule).
;;
;; Runs are folders of facts; this file also renders their run.ec.org and the
;; morning agenda. Everything here is checked by test/org_jobs_test.ec without
;; a daemon.

(ns stellar.core.org-jobs)

(defn- s [v] (if (nil? v) "" (str v)))
(defn- blank? [v] (= 0 (count (trim (s v)))))
(defn- lower [v] (lower-case (s v)))

(defn parse-int [x]
  (let [p (try (Integer/parse (trim (s x)) 10) (catch _ nil))]
    (cond (int? p) p
          (and (tuple? p) (int? (elem p 0))) (elem p 0)
          :else nil)))

(defn sha16 [text]
  (subs (lower-case (binary/encode_hex (ec.io.crypto/sha256 (s text)))) 0 16))

(defn slug [text]
  (let [t (String/replace (lower text) #"[^a-z0-9]+" "-")
        t (String/replace t #"^-+|-+$" "")]
    (if (> (count t) 48) (String/replace (subs t 0 48) #"-+$" "") t)))

;; ── Time: civil dates without a calendar library ─────────────────────────────
;; Local time is epoch-ms shifted by the host's UTC offset; the daemon passes
;; that offset in. Days are counted from 1970-01-01 (a Thursday).

(def minute-ms 60000)
(def hour-ms 3600000)
(def day-ms 86400000)

(defn days-from-civil [y m d]
  (let [y (if (<= m 2) (- y 1) y)
        era (quot (if (>= y 0) y (- y 399)) 400)
        yoe (- y (* era 400))
        mp (mod (+ m 9) 12)
        doy (+ (quot (+ (* 153 mp) 2) 5) (- d 1))
        doe (+ (* yoe 365) (quot yoe 4) (- (quot yoe 100)) doy)]
    (+ (* era 146097) doe -719468)))

(defn civil-from-days [z]
  (let [z (+ z 719468)
        era (quot (if (>= z 0) z (- z 146096)) 146097)
        doe (- z (* era 146097))
        yoe (quot (- doe (quot doe 1460) (- (quot doe 36524)) (quot doe 146096)) 365)
        y (+ yoe (* era 400))
        doy (- doe (- (+ (* 365 yoe) (quot yoe 4)) (quot yoe 100)))
        mp (quot (+ (* 5 doy) 2) 153)
        d (+ (- doy (quot (+ (* 153 mp) 2) 5)) 1)
        m (if (< mp 10) (+ mp 3) (- mp 9))]
    [(if (<= m 2) (+ y 1) y) m d]))

(def weekdays ["Thu" "Fri" "Sat" "Sun" "Mon" "Tue" "Wed"])

(defn- pad2 [n] (if (< n 10) (str "0" n) (str n)))

(defn local-parts
  "Local epoch-ms → {:y :m :d :h :mi :dow \"Sat\" :minute-of-day n}."
  [lms]
  (let [days (quot (- lms (mod lms day-ms)) day-ms)
        [y m d] (civil-from-days days)
        msd (mod lms day-ms)
        h (quot msd hour-ms)
        mi (quot (mod msd hour-ms) minute-ms)]
    {:y y :m m :d d :h h :mi mi :dow (nth weekdays (mod days 7)) :minute-of-day (+ (* h 60) mi)}))

(defn org-stamp
  "[2026-12-12 Sat 02:13] for local epoch-ms (inactive, as org logs use)."
  [lms]
  (let [p (local-parts lms)]
    (str "[" (:y p) "-" (pad2 (:m p)) "-" (pad2 (:d p)) " " (:dow p) " " (pad2 (:h p)) ":" (pad2 (:mi p)) "]")))

(defn compact-stamp [lms]
  (let [p (local-parts lms)]
    (str (:y p) (pad2 (:m p)) (pad2 (:d p)) "-" (pad2 (:h p)) (pad2 (:mi p)))))

(defn parse-timestamp
  "<2026-12-12 Sat 06:00 ++1d> → {:y :m :d :h :mi :repeat {:kind \"++\" :n 1 :unit \"d\"}}."
  [text]
  (when-let [m (re-find #"[<\[](\d{4})-(\d{2})-(\d{2})(?:\s+[^\s\d>\]]+)?(?:\s+(\d{1,2}):(\d{2}))?(?:\s+(\.\+|\+\+|\+)(\d+)([hdwmy]))?[^>\]]*[>\]]" (s text))]
    (let [[_ y mo d h mi rk rn ru] m]
      {:y (parse-int y) :m (parse-int mo) :d (parse-int d)
       :h (or (parse-int h) 0) :mi (or (parse-int mi) 0)
       :repeat (when rk {:kind rk :n (parse-int rn) :unit ru})})))

(defn stamp->local-ms [ts]
  (+ (* (days-from-civil (:y ts) (:m ts) (:d ts)) day-ms) (* (:h ts) hour-ms) (* (:mi ts) minute-ms)))

(defn- add-months [lms n]
  (let [p (local-parts lms)
        total (+ (* (:y p) 12) (- (:m p) 1) n)
        y (quot total 12)
        m (+ (mod total 12) 1)]
    (+ (* (days-from-civil y m (min (:d p) 28)) day-ms) (mod lms day-ms))))

(defn- step [lms {:keys [n unit]}]
  (cond
    (= unit "h") (+ lms (* n hour-ms))
    (= unit "d") (+ lms (* n day-ms))
    (= unit "w") (+ lms (* n 7 day-ms))
    (= unit "m") (add-months lms n)
    (= unit "y") (add-months lms (* 12 n))
    :else nil))

(defn latest-occurrence
  "The most recent occurrence of `ts` at or before local `now`, or nil when it
   lies in the future. A repeater never replays missed days: only the latest
   due occurrence fires."
  [ts now]
  (when ts
    (let [base (stamp->local-ms ts)
          rep (:repeat ts)]
      (cond
        (> base now) nil
        (or (nil? rep) (nil? (:n rep)) (< (:n rep) 1)) base
        (contains? #{"h" "d" "w"} (:unit rep))
        (let [len (- (step 0 rep) 0)]
          (+ base (* len (quot (- now base) len))))
        :else
        (loop [t base]
          (let [nx (step t rep)]
            (if (or (nil? nx) (> nx now)) t (recur nx))))))))

(defn parse-duration
  "15m · 2h · 1d · 30s · 1w → ms (nil when unreadable)."
  [text]
  (when-let [[_ n u] (re-find #"^\s*(\d+)\s*([smhdw])\s*$" (s text))]
    (* (parse-int n) (get {"s" 1000 "m" minute-ms "h" hour-ms "d" day-ms "w" (* 7 day-ms)} u))))

(defn parse-effort
  "Org effort 0:45 or 1:30 → ms; also accepts 45m style durations."
  [text]
  (if-let [[_ h m] (re-find #"^\s*(\d+):(\d{2})\s*$" (s text))]
    (+ (* (parse-int h) hour-ms) (* (parse-int m) minute-ms))
    (parse-duration text)))

(defn in-hours?
  "`window` like 20:00-07:00 (wraps midnight); blank means always."
  [window minute-of-day]
  (if (blank? window)
    true
    (if-let [[_ ah am bh bm] (re-find #"(\d{1,2}):(\d{2})\s*-\s*(\d{1,2}):(\d{2})" (s window))]
      (let [a (+ (* 60 (parse-int ah)) (parse-int am))
            b (+ (* 60 (parse-int bh)) (parse-int bm))]
        (if (<= a b)
          (and (>= minute-of-day a) (< minute-of-day b))
          (or (>= minute-of-day a) (< minute-of-day b))))
      true)))

;; ── Org reading ──────────────────────────────────────────────────────────────

(defn parse-todo-line
  "\"ACTIVE PAUSED | OFF\" → {:todo [...] :done [...]}; without a bar the last
   word is the done state, as in org."
  [text]
  (let [t (trim (String/replace (s text) #"\([^)]*\)" ""))
        [a b] (if (String/contains? t "|")
                (let [i (index-of t "|")] [(subs t 0 i) (subs t (+ i 1))])
                (let [ws (re-seq #"\S+" t)]
                  [(join " " (butlast ws)) (s (last ws))]))
        words (fn [x] (vec (remove blank? (re-seq #"\S+" (trim x)))))]
    {:todo (words a) :done (words b)}))

(defn- split-tags [text]
  (vec (remove blank? (String/split (s text) ":"))))

(defn parse-headline
  "A headline line → {:level :state :priority :title :tags}, or nil."
  [line keywords]
  (when-let [[_ stars rest] (re-find #"^(\*+)\s+(.*)$" (s line))]
    (let [[_ body tagstr] (or (re-find #"^(.*?)\s+(:[\w@#%:]+:)\s*$" rest) [nil rest nil])
          words (re-seq #"\S+" (trim body))
          kw (first words)
          state (when (contains? (set keywords) kw) kw)
          body (if state (trim (subs (trim body) (count kw))) (trim body))
          [_ pri after] (or (re-find #"^\[#([A-Z0-9])\]\s*(.*)$" body) [nil nil body])]
      {:level (count stars) :state state :priority pri :title (trim after)
       :tags (split-tags tagstr)})))

(defn- keyword-line [line]
  (when-let [[_ k v] (re-find #"^\s*#\+([A-Za-z_]+):\s*(.*)$" (s line))]
    [(upper-case k) (trim v)]))

(defn- read-properties
  "Lines of a :PROPERTIES: drawer → uppercase-keyed map; KEY+ appends, as org."
  [lines]
  (reduce (fn [m line]
            (if-let [[_ k plus v] (re-find #"^\s*:([A-Za-z0-9_@#%-]+?)(\+)?:\s*(.*)$" (s line))]
              (let [k (upper-case k)
                    v (trim v)]
                (if (and plus (contains? m k)) (assoc m k (str (get m k) " " v)) (assoc m k v)))
              m))
          {} lines))

(defn- drawer-split
  "Separate planning, the first property drawer and other drawers from body lines."
  [lines]
  (loop [ls lines planning [] props [] body [] state :head]
    (if (empty? ls)
      {:planning planning :props props :body body}
      (let [l (first ls) t (trim l)]
        (cond
          (and (= state :head) (re-find #"^(SCHEDULED|DEADLINE|CLOSED):" t))
          (recur (rest ls) (conj planning t) props body :head)

          (and (contains? #{:head :body} state) (= (upper-case t) ":PROPERTIES:") (empty? props))
          (recur (rest ls) planning props body :props)

          (= state :props)
          (if (= (upper-case t) ":END:")
            (recur (rest ls) planning props body :body)
            (recur (rest ls) planning (conj props t) body :props))

          (and (not= state :drawer) (re-find #"^:[A-Z]+:$" t) (not= (upper-case t) ":END:"))
          (recur (rest ls) planning props body :drawer)

          (= state :drawer)
          (recur (rest ls) planning props body (if (= (upper-case t) ":END:") :body :drawer))

          :else
          (recur (rest ls) planning props (conj body l) :body))))))

(defn- trim-blank-lines [lines]
  (let [xs (vec (drop-while blank? lines))]
    (vec (reverse (drop-while blank? (reverse xs))))))

(defn- dedent [lines]
  (let [ind (fn [l] (count (second (re-find #"^(\s*)" l))))
        ns (map ind (remove blank? lines))
        n (if (empty? ns) 0 (apply min ns))]
    (vec (map #(if (>= (count %) n) (subs % n) (trim %)) lines))))

(defn parse-doc
  "Read a jobs document. Returns
   {:keywords {} :todo [...] :done [...] :filetags [] :properties {} :macros {}
    :jobs [...] :notes [...]}"
  [text]
  (let [lines (String/split (s text) "\n")
        pre (take-while #(not (re-find #"^\*+\s" %)) lines)
        kws (keep keyword-line pre)
        todo-line (some (fn [[k v]] (when (contains? #{"TODO" "SEQ_TODO" "TYP_TODO"} k) v)) kws)
        {:keys [todo done]} (if todo-line (parse-todo-line todo-line) {:todo ["ACTIVE" "PAUSED"] :done ["OFF"]})
        keywords (into {} (map vec kws))
        filetags (vec (mapcat (fn [[k v]] (when (= k "FILETAGS") (split-tags (String/replace v #"\s+" ":")))) kws))
        fprops (reduce (fn [m [k v]]
                         (if (= k "PROPERTY")
                           (let [[_ pk pv] (or (re-find #"^(\S+)\s+(.*)$" v) [nil v ""])]
                             (assoc m (upper-case pk) (trim pv)))
                           m))
                       {} kws)
        macros (reduce (fn [m [k v]]
                         (if (= k "MACRO")
                           (let [[_ mk mv] (or (re-find #"^(\S+)\s*(.*)$" v) [nil v ""])]
                             (assoc m (lower mk) mv))
                           m))
                       {} kws)
        all-kw (vec (concat todo done))
        ;; level-1 sections: [headline-index lines...]
        sections (loop [ls (map-indexed vector lines) cur nil out []]
                   (if (empty? ls)
                     (if cur (conj out cur) out)
                     (let [[i l] (first ls)]
                       (if (re-find #"^\*\s" l)
                         (recur (rest ls) {:line (+ i 1) :lines [l]} (if cur (conj out cur) out))
                         (recur (rest ls) (if cur (update cur :lines conj l) cur) out)))))
        read-section
        (fn [{:keys [line lines]}]
          (let [h (parse-headline (first lines) all-kw)
                own (rest lines)
                child-at (some (fn [[i l]] (when (re-find #"^\*\*+\s" l) i)) (map-indexed vector own))
                mine (if child-at (take child-at own) own)
                children (if child-at (drop child-at own) [])
                {:keys [planning props body]} (drawer-split mine)
                sched (some #(when (starts-with? % "SCHEDULED:") (parse-timestamp %)) planning)
                p (merge fprops (read-properties props))
                source (join "\n" lines)
                id (if (blank? (get p "ID")) (slug (:title h)) (slug (get p "ID")))]
            (assoc h
                   :id id
                   :line line
                   :active? (= (:state h) (first todo))
                   :props p
                   :tags (vec (distinct (concat filetags (:tags h))))
                   :scheduled sched
                   :body (join "\n" (dedent (trim-blank-lines body)))
                   :children (vec (keep #(when-let [ch (parse-headline % all-kw)] (:title ch))
                                        (filter #(re-find #"^\*\*\s" %) children)))
                   :source source
                   :revision (sha16 source))))
        parsed (map read-section sections)]
    {:keywords keywords :todo todo :done done :filetags filetags :properties fprops :macros macros
     :jobs (vec (filter :state parsed))
     :notes (vec (map :title (remove :state parsed)))}))

(defn review-problems [job]
  (let [p (:props job)
        runtime (get p "RUNTIME")
        packages (remove blank? (re-seq #"\S+" (s (get p "PACKAGES"))))
        allow (set (remove blank? (re-seq #"\S+" (s (get p "ALLOW")))))]
    (cond
      (and (blank? runtime) (empty? allow) (blank? (get p "PACKAGES"))) []
      (not= runtime "ecvm") ["Use :RUNTIME: ecvm for review permissions and packages"]
      (or (not= "github-prs" (get p "SOURCE"))
          (not= "claude" (get p "AGENT" "claude"))
          (contains? (set (:tags job)) "full_access")
          (not (contains? #{"" "github-comment"} (s (get p "PUBLISH"))))
          (not (re-find #"^[a-zA-Z0-9_-]+/[a-zA-Z0-9_-][a-zA-Z0-9_.-]*$" (s (get p "REPO")))))
      ["ECVM reviews require github-prs, owner/repo, restricted Claude and optional github-comment"]
      (or (> (count packages) 46) (some #(not (re-find #"^[a-zA-Z0-9_][a-zA-Z0-9_.+-]*$" %)) packages))
      ["ECVM accepts up to 46 space-separated nixpkgs attributes"]
      (some #(not (contains? #{"pr.comment" "pr.suggest" "pr.push"} %)) allow)
      ["Unknown ECVM permission. Supported permissions are pr.comment, pr.suggest and pr.push"]
      (and (contains? allow "pr.suggest") (not (contains? allow "pr.comment")))
      ["pr.suggest requires pr.comment"]
      :else [])))

(defn job-problems
  "Sentences about a job that will not run as written."
  [job sources agents]
  (let [p (:props job)
        src (get p "SOURCE")]
    (vec (concat (review-problems job)
           (when (and (blank? src) (nil? (:scheduled job)))
             [(str (:title job) ": no :SOURCE: and no SCHEDULED: timestamp, so nothing triggers it")])
           (when (and (not (blank? src)) (not (contains? (set sources) src)))
             [(str (:title job) ": unknown source " src)])
           (when (and (not (blank? (get p "AGENT"))) (not (contains? (set agents) (get p "AGENT"))))
             [(str (:title job) ": unknown agent " (get p "AGENT"))])
           (when (blank? (:body job))
             [(str (:title job) ": the body is the prompt, and it is empty")])
           (when (and (not (blank? (get p "EVERY"))) (nil? (parse-duration (get p "EVERY"))))
             [(str (:title job) ": :EVERY: " (get p "EVERY") " is not a duration like 15m")])))))

;; ── Macros: {{{name}}}, {{{name(a,b)}}}, {{{property(KEY)}}}, #+MACRO ─────────

(defn- macro-args [argstr]
  (if (blank? argstr) [] (vec (map trim (String/split argstr ",")))))

(defn- macro-value [nm args {:keys [vars macros props keywords]}]
  (let [n (lower nm)]
    (cond
      (= n "property") (get props (upper-case (s (first args))))
      (= n "keyword") (get keywords (upper-case (s (first args))))
      (contains? (or vars {}) n) (s (get vars n))
      (contains? (or macros {}) n)
      (reduce (fn [acc [i a]] (String/replace acc (str "$" (+ i 1)) a))
              (get macros n) (map-indexed vector args))
      :else nil)))

(defn expand-macros
  "Replace org macros. Unknown macros stay visible so the author sees them."
  [text ctx]
  (loop [t (s text) out ""]
    (if-let [m (re-find #"\{\{\{([A-Za-z][\w-]*)(?:\(([^)]*)\))?\}\}\}" t)]
      (let [[whole nm argstr] m
            i (index-of t whole)
            v (macro-value nm (macro-args argstr) ctx)]
        (recur (subs t (+ i (count whole)))
               (str out (subs t 0 i) (if (nil? v) whole v))))
      (str out t))))

;; ── Org match syntax: +tag-tag PROP="v" PROP={re} PROP>3 a|b ─────────────────

(defn- split-top-level [expr ch]
  (loop [i 0 depth 0 quote? false start 0 out []]
    (if (>= i (count expr))
      (conj out (subs expr start))
      (let [c (subs expr i (+ i 1))]
        (cond
          (and (= c "\"") (not= depth 1)) (recur (+ i 1) depth (not quote?) start out)
          quote? (recur (+ i 1) depth quote? start out)
          (= c "{") (recur (+ i 1) 1 quote? start out)
          (= c "}") (recur (+ i 1) 0 quote? start out)
          (and (= c ch) (= depth 0)
               (not (and (> i 0) (= (subs expr (- i 1) i) "\\"))))
          (recur (+ i 1) depth quote? (+ i 1) (conj out (subs expr start i)))
          :else (recur (+ i 1) depth quote? start out))))))

(def ^:private term-re
  #"^([+&-]?)([A-Za-z_@#%][\w@#%-]*)(?:(<>|>=|<=|==|=|<|>)(\"(?:[^\"\\\\]|\\\\.)*\"|\{[^}]*\}|[^\s+&|-][^\s+&|]*))?")

(defn- match-term [m]
  (let [[whole sign nm op v] m]
    (if op
      {:neg? (= sign "-") :prop (lower nm) :op op
       :val (cond
              (starts-with? v "\"") {:str (subs v 1 (- (count v) 1))}
              (starts-with? v "{") {:re (subs v 1 (- (count v) 1))}
              (parse-int v) {:num (parse-int v)}
              :else {:str v})}
      {:neg? (= sign "-") :tag (lower nm)})))

(defn- parse-group [grp]
  (loop [g (trim grp) terms []]
    (if (blank? g)
      terms
      (let [m (re-find term-re g)]
        (if m
          (recur (trim (subs g (count (first m)))) (conj terms (match-term m)))
          (recur (trim (subs g 1)) terms))))))

;; Written with reduce: the earlier `for` + `loop` + `if-let` version returned
;; an extra nil group from its second call on (enchant-native a2979e660; not
;; yet minimised). The suite pins repeated calls.
(defn parse-match
  "Org match string → [[term ...] ...] (outer: OR, inner: AND)."
  [expr]
  (reduce (fn [acc grp] (if (blank? grp) acc (conj acc (parse-group grp))))
          [] (split-top-level (trim (s expr)) "|")))

(defn- emacs-re->re [r]
  (-> (s r) (String/replace "\\|" "|") (String/replace "\\(" "(") (String/replace "\\)" ")")))

(defn- compare-term [{:keys [op val]} actual]
  (let [a (s actual)]
    (cond
      (:re val) (let [hit (some? (re-find (re-pattern (emacs-re->re (:re val))) a))]
                  (if (= op "<>") (not hit) hit))
      (:num val) (let [n (parse-int a)]
                   (and (some? n)
                        (cond (or (= op "=") (= op "==")) (= n (:num val))
                              (= op "<>") (not= n (:num val))
                              (= op ">") (> n (:num val))
                              (= op "<") (< n (:num val))
                              (= op ">=") (>= n (:num val))
                              (= op "<=") (<= n (:num val))
                              :else false)))
      :else (let [v (:str val)]
              (cond (or (= op "=") (= op "==")) (= a v)
                    (= op "<>") (not= a v)
                    (= op ">") (> (compare a v) 0)
                    (= op "<") (< (compare a v) 0)
                    (= op ">=") (>= (compare a v) 0)
                    (= op "<=") (<= (compare a v) 0)
                    :else false)))))

(defn match?
  "Does an item {:tags [...] :facts {\"k\" v}} satisfy org match `expr`?
   Blank matches everything."
  [expr item]
  (let [groups (parse-match expr)
        tags (set (map lower (:tags item)))
        facts (into {} (map (fn [[k v]] [(lower (if (keyword? k) (name k) k)) v]) (or (:facts item) {})))]
    (if (empty? groups)
      true
      (boolean
        (some (fn [terms]
                (every? (fn [t]
                          (let [hit (if (:tag t)
                                      (contains? tags (:tag t))
                                      (compare-term t (get facts (:prop t))))]
                            (if (:neg? t) (not hit) hit)))
                        terms))
              groups)))))

;; ── Runs: facts → state → run.ec.org ─────────────────────────────────────────
;; A run is a folder: run.json (what it is), facts.jsonl (what happened, append
;; only), prompt.md, report.ec.org, job.ec.org (the job's source at its revision).

(def run-states ["QUEUED" "RUNNING" "REVIEW" "PUBLISHING" "PUBLISHED" "DISMISSED" "FAILED"])
(def terminal-states #{"PUBLISHED" "DISMISSED" "FAILED"})

(defn run-dir-name [created-lms key]
  (str (compact-stamp created-lms) "--" (slug key)))

(defn run-state [facts]
  (or (get (last (filter #(= (get % "a") "state") facts)) "v") "QUEUED"))

(defn fact-value [facts a]
  (get (last (filter #(= (get % "a") a) facts)) "v"))

(defn- demote [text n]
  (let [stars (apply str (repeat n "*"))]
    (join "\n" (map #(if (re-find #"^\*+\s" %) (str stars %) %) (String/split (s text) "\n")))))

(defn report-meta
  "Read #+title and the first property drawer of a report."
  [text]
  (let [lines (String/split (s text) "\n")
        title (some #(when-let [[_ v] (re-find #"^#\+(?:title|TITLE):\s*(.*)$" %)] (trim v)) lines)
        {:keys [props]} (drawer-split (drop-while #(not (re-find #"^\s*:PROPERTIES:" %)) lines))]
    {:title title :props (read-properties props)}))

(defn report-body
  "A report without its #+keywords and leading property drawer."
  [text]
  (let [lines (vec (remove #(re-find #"^#\+[A-Za-z_]+:" %) (String/split (s text) "\n")))
        {:keys [body]} (drawer-split lines)]
    (join "\n" (trim-blank-lines body))))

(defn render-logbook [facts tz]
  (let [entries (reverse
                  (keep (fn [f]
                          (let [t (+ (or (get f "t") 0) tz)]
                            (cond
                              (= (get f "a") "state")
                              (str "- State " (pr-str (s (get f "v"))) " from " (pr-str (s (get f "from"))) " " (org-stamp t))
                              (= (get f "a") "note")
                              (str "- Note taken on " (org-stamp t) " \\\\\n  " (s (get f "v")))
                              :else nil)))
                        facts))]
    (if (empty? entries) "" (str ":LOGBOOK:\n" (join "\n" entries) "\n:END:\n"))))

(defn render-run-org
  "run.ec.org: the run as an org entry (state, properties, logbook, report)."
  [run facts report tz]
  (let [st (run-state facts)
        meta (report-meta report)
        props (cond-> [["JOB" (:job run)] ["KEY" (:key run)] ["REVISION" (:revision run)]
                       ["SESSION" (s (fact-value facts "session"))] ["CREATED" (org-stamp (+ (:created run) tz))]]
                (get (:props meta) "VERDICT") (conj ["VERDICT" (get (:props meta) "VERDICT")]))]
    (str "#+title: " (:title run) "\n"
         "#+TODO: QUEUED RUNNING REVIEW PUBLISHING | PUBLISHED DISMISSED FAILED\n\n"
         "* " st (if (:priority run) (str " [#" (:priority run) "]") "") " " (:title run)
         (if (empty? (:tags run)) "" (str "  :" (join ":" (:tags run)) ":")) "\n"
         ":PROPERTIES:\n"
         (join "" (map (fn [[k v]] (str ":" k ": " (s v) "\n")) props))
         ":END:\n"
         (render-logbook facts tz)
         (if (blank? (report-body report)) "" (str "\n" (demote (report-body report) 1) "\n")))))

;; ── The morning agenda ───────────────────────────────────────────────────────

(def agenda-order {"REVIEW" 0 "PUBLISHING" 1 "RUNNING" 2 "QUEUED" 3 "FAILED" 4})

(defn agenda-runs
  "Runs worth looking at, in reading order: to review (priority, oldest first),
   then running, queued, failed."
  [runs]
  (vec (sort-by (fn [r] [(get agenda-order (:state r) 9) (or (:priority r) "B") (or (:created r) 0)])
                (filter (fn [r] (contains? agenda-order (:state r))) runs))))

(defn- wrap-line [line width]
  (let [ind (second (re-find #"^(\s*(?:[-+]\s+(?:\[[ X-]\]\s+)?|\d+[.)]\s+)?)" line))
        hang (apply str (repeat (count ind) " "))
        words (re-seq #"\S+" (trim (subs line (count ind))))]
    (loop [ws words cur ind out []]
      (if (empty? ws)
        (conj out cur)
        (let [w (first ws)
              cand (if (= (trim cur) (trim ind)) (str cur w) (str cur " " w))]
          (if (and (> (count cand) width) (not= (trim cur) (trim ind)))
            (recur (rest ws) (str hang w) (conj out cur))
            (recur (rest ws) cand out)))))))

(defn fill-org
  "Hard-wrap prose and list items to `width`; leave headings, tables, blocks,
   drawers and keywords untouched."
  [text width]
  (let [lines (String/split (s text) "\n")]
    (loop [ls lines block? false out []]
      (if (empty? ls)
        (join "\n" out)
        (let [l (first ls) t (trim l)
              begin? (re-find #"^#\+(?:begin|BEGIN)_" t)
              end? (re-find #"^#\+(?:end|END)_" t)]
          (cond
            begin? (recur (rest ls) true (conj out l))
            end? (recur (rest ls) false (conj out l))
            (or block? (<= (count l) width) (re-find #"^\*+\s" l) (starts-with? t "|")
                (starts-with? t ":") (starts-with? t "#+"))
            (recur (rest ls) block? (conj out l))
            :else (recur (rest ls) block? (into out (wrap-line l width)))))))))

(defn org-tag
  "A job id as an Org tag (letters, digits, _ @ # %)."
  [x]
  (String/replace (slug x) "-" "_"))

(defn agenda-entry-body
  "The text written under a run's agenda entry (the report body, demoted
   one level), or nil when the entry carries no report."
  [r]
  (when (and (= (:state r) "REVIEW") (not (blank? (report-body (:report r)))))
    (demote (report-body (:report r)) 1)))

(defn render-agenda
  "One document for the morning: every run to review with its report inline,
   then what is still running, queued or failed. `runs` carry :state :title
   :job :priority :created :dir :session :report :facts."
  [runs tz now]
  (let [rs (agenda-runs runs)
        by (group-by :state rs)
        n-review (count (get by "REVIEW"))
        head (str "#+title: Loomux runs\n"
                  "#+TODO: QUEUED RUNNING REVIEW PUBLISHING | PUBLISHED DISMISSED FAILED\n"
                  "#+TODO: TODO NEXT | DONE\n"
                  "Updated " (org-stamp (+ now tz)) " · " n-review " to review · "
                  (count (get by "RUNNING")) " running · " (count (get by "QUEUED")) " queued"
                  (if (seq (get by "FAILED")) (str " · " (count (get by "FAILED")) " failed") "") "\n"
                  "Change an entry's state and save: DISMISSED dismisses the run, PUBLISHED publishes it.\n"
                  "Edits to an entry's text are saved back to its report.\n")
        entry (fn [r]
                (let [meta (report-meta (:report r))
                      verdict (get (:props meta) "VERDICT")]
                  (str "\n* " (:state r) (if (:priority r) (str " [#" (:priority r) "]") "") " " (:title r)
                       "  :" (org-tag (:job r)) ":\n"
                       ":PROPERTIES:\n"
                       ":RUN: " (:dir r) "\n"
                       (if (blank? (:session r)) "" (str ":SESSION: " (:session r) "\n"))
                       (if (blank? verdict) "" (str ":VERDICT: " verdict "\n"))
                       ":END:\n"
                       (cond
                         (agenda-entry-body r)
                         (str (agenda-entry-body r) "\n")
                         (= (:state r) "REVIEW") "  (no report was written: open the session)\n"
                         (= (:state r) "FAILED") (str "  " (s (fact-value (:facts r) "error")) "\n")
                         :else ""))))]
    (str head (if (empty? rs) "\nNothing to review. Jobs are listening.\n" (join "" (map entry rs))))))

;; ── Reading an edited agenda back ────────────────────────────────────────
;; The agenda is a document you edit: an entry's state says what to do with
;; its run, and its text is the run's report.

(defn promote
  "Undo `demote` by one level: every headline loses one star."
  [text]
  (join "\n" (map #(if (re-find #"^\*\*+\s" %) (subs % 1) %) (String/split (s text) "\n"))))

(defn agenda-entries
  "The run entries of an agenda document: [{:state :title :run :body}],
   where :body is the entry's text after its property drawer, as written."
  [text]
  (let [lines (String/split (s text) "\n")
        states (set run-states)]
    (loop [ls lines cur nil out []]
      (let [finish (fn [out cur]
                     (if cur
                       (conj out (assoc cur :body (join "\n" (trim-blank-lines (:lines cur)))))
                       out))]
        (if (empty? ls)
          (mapv #(dissoc % :lines :in-drawer) (finish out cur))
          (let [l (first ls)]
            (if-let [[_ kw tail] (re-find #"^\*\s+(\S+)\s*(.*)$" l)]
              (recur (rest ls)
                     (when (contains? states kw) {:state kw :title (trim tail) :run nil :lines [] :in-drawer false :drawer-done false})
                     (finish out cur))
              (cond
                (nil? cur) (recur (rest ls) cur out)
                (and (not (:drawer-done cur)) (= ":PROPERTIES:" (trim l))) (recur (rest ls) (assoc cur :in-drawer true) out)
                (:in-drawer cur)
                (if (= ":END:" (trim l))
                  (recur (rest ls) (assoc cur :in-drawer false :drawer-done true) out)
                  (let [[_ k v] (or (re-find #"^\s*:([A-Za-z_]+):\s*(.*)$" l) [nil nil nil])]
                    (recur (rest ls) (if (= k "RUN") (assoc cur :run (trim v)) cur) out)))
                :else (recur (rest ls) (update cur :lines conj l) out)))))))))

(defn report-header
  "A report's text before its first headline (#+title, property drawer)."
  [report]
  (let [lines (String/split (s report) "\n")]
    (join "\n" (take-while #(not (re-find #"^\*+\s" %)) lines))))

(defn report-with-body
  "`report` with its body replaced by the promoted agenda entry `body`."
  [report body]
  (let [h (trim (report-header report))]
    (str (if (blank? h) "" (str h "\n\n")) (promote body) "\n")))

(defn agenda-actions
  "What an edited agenda asks for, given the runs as they are and the entry
   bodies as they were written ({run-dir body}). Returns
   [{:do :dismiss|:publish|:report :run dir :body b} …]."
  [text runs written]
  (let [by-dir (into {} (map (fn [r] [(:dir r) r]) runs))]
    (vec (mapcat (fn [e]
                   (let [r (get by-dir (:run e))]
                     (when r
                       (concat
                         (when (and (= (:state r) "REVIEW") (not= (:body e) (s (get written (:run e))))
                                    (not (blank? (:body e))) (not (String/contains? (:body e) "(no report was written")))
                           [{:do :report :run (:run e) :body (:body e)}])
                         (when (and (= (:state r) "REVIEW") (not= (:state e) "REVIEW"))
                           (cond (contains? #{"DISMISSED" "FAILED"} (:state e)) [{:do :dismiss :run (:run e)}]
                                 (contains? #{"PUBLISHED" "PUBLISHING"} (:state e)) [{:do :publish :run (:run e)}]
                                 :else nil))))))
                 (agenda-entries text)))))
