;; Loomux Work model: the pure decisions behind the Work tab.
;;
;; Everything here is a function of plain data (items, messages, visits, key
;; bytes, clock) so the rail order, project ranking, thread grouping and key
;; translation are checked in milliseconds by test/work_model_test.ec without a
;; daemon, PTYs or a terminal. loom_mux.ec only renders and dispatches.

(ns stellar.core.work-model
  (:require [stellar.core.tailnet-sync :as tailnet-sync]))

(defn- s [v] (if (nil? v) "" (str v)))
(defn- blank? [v] (= 0 (count (trim (s v)))))
(defn- lower [v] (String/downcase (s v)))
(defn- parse-long [x]
  (let [p (try (Integer/parse x 10) (catch _ nil))]
    (cond (int? p) p
          (and (tuple? p) (int? (elem p 0))) (elem p 0)
          :else 0)))

;; ── Frecency ─────────────────────────────────────────────────────────────────
;; A visit is a millisecond timestamp. Recent visits weigh more, repeated
;; visits add up, and a project nobody opened for a quarter barely counts.

(def visit-cap 24)
(def day-ms 86400000)

(defn visit-weight [age-ms]
  (cond
    (< age-ms (* 4 3600000)) 100
    (< age-ms day-ms) 80
    (< age-ms (* 4 day-ms)) 60
    (< age-ms (* 14 day-ms)) 30
    (< age-ms (* 31 day-ms)) 10
    (< age-ms (* 90 day-ms)) 3
    :else 1))

(defn frecency-score [visits now]
  (reduce + 0 (map #(visit-weight (max 0 (- now %))) (or visits []))))

(defn record-visit
  "Append a visit for `k`, keeping the most recent `visit-cap`."
  [visits-map k now]
  (if (blank? k)
    visits-map
    (let [prev (vec (or (get visits-map k) []))
          nxt (conj prev now)
          n (count nxt)]
      (assoc visits-map k (if (> n visit-cap) (subvec nxt (- n visit-cap)) nxt)))))

(defn project-score
  "Visits dominate; an open session and a recently touched checkout lift a
   project you have not visited through Loom yet."
  [proj visits-map open-paths now]
  (let [p (s (:path proj))
        touched (or (:touched-ms proj) 0)]
    (+ (frecency-score (get visits-map p) now)
       (if (contains? open-paths p) 50 0)
       (if (> touched 0) (quot (visit-weight (max 0 (- now touched))) 4) 0))))

(defn rank-projects [projects visits-map open-paths now]
  (vec (sort-by (fn [p] [(- (project-score p visits-map open-paths now))
                         (- (or (:touched-ms p) 0))
                         (lower (:name p))])
                (or projects []))))

;; ── Where you actually work ──────────────────────────────────────────────────
;; Agent session logs (Claude Code, Codex) record the folder each session ran
;; in. Those are the projects that matter, wherever they sit on disk, so their
;; sessions count as visits next to the ones Loom records itself.

(defn merge-visits
  "Union of two path -> [ms ...] maps, oldest first, `visit-cap` newest kept."
  [a b]
  (reduce (fn [m [k vs]]
            (let [all (vec (sort (into (vec (or (get m k) [])) (or vs []))))
                  n (count all)]
              (assoc m k (if (> n visit-cap) (subvec all (- n visit-cap)) all))))
          (or a {})
          (or b {})))

(defn activity-visits
  "[[root ms] ...] (one pair per agent session) -> path -> [ms ...]."
  [pairs]
  (merge-visits {} (reduce (fn [m [k ms]] (if (or (blank? k) (not (number? ms))) m (update m k (fnil conj []) ms)))
                           {} (or pairs []))))

(def dormant-ms (* 45 day-ms))

(defn dormant?
  "Nobody worked here lately: no session in Loom or an agent log, nothing open,
   and the checkout itself unchanged for six weeks. Hidden until searched for."
  [proj visits-map open-paths now]
  (let [p (s (:path proj))
        touched (or (:touched-ms proj) 0)
        recent (filter #(< (- now %) dormant-ms) (or (get visits-map p) []))]
    (and (empty? recent)
         (not (contains? open-paths p))
         (not (:custom? proj))
         (>= (- now touched) dormant-ms))))

;; ── Triage: sessions grouped like a sidebar ──────────────────────────────────
;; Status comes from the pane state and the park bucket. Modes:
;;   :project  projects, each with its sessions (parked last); order below
;;   :status   NEEDS YOU / RUNNING / IDLE, parked folded away
;;   :parked   only parked sessions, to revisit them
;;
;; In :project mode two orders apply, chosen with an options map
;; {:projects ORDER :sessions ORDER} (see `triage-orders`). An ORDER is a
;; named keyword or a function returning a sort key (ascending):
;;   projects: (fn [sessions] key)   one project's live sessions
;;   sessions: (fn [session] key)    one session item
;; The default orders by creation: the project where you last opened a
;; session comes first, so the rail moves only when you start something.
;; Each item carries :created-seq (tab number, increasing) and :seq (its
;; position in the input).

(def modes [:project :status :parked])

(defn session-status [item]
  (let [b (s (or (:bucket item) "active"))
        st (s (or (:state item) "idle"))]
    (cond
      (= b "archived") :archived
      (= b "parked") :parked
      (or (= st "blocked") (= st "stuck")) :needs-you
      (= st "working") :running
      :else :idle)))

(def status-rank {:needs-you 0 :running 1 :idle 2 :parked 3 :archived 4})
(def status-label {:needs-you "NEEDS YOU" :running "RUNNING" :idle "IDLE" :parked "PARKED"})

(defn- by-urgency
  "Status first, then the order sessions were opened: rows never reshuffle
   while an agent is printing."
  [items]
  (vec (map second (sort-by (fn [[i it]] [(get status-rank (session-status it) 9) i])
                            (map-indexed vector items)))))

(defn status-counts [items]
  (reduce (fn [m it] (update m (session-status it) (fnil inc 0))) {} (or items [])))

(defn rail-row [item]
  (let [status (session-status item)
        state (if (= status :parked) "parked" (str (or (:state item) "idle")))]
    {:status (name status) :state state
     :glyph (get {"parked" "⏸" "blocked" "⚡" "stuck" "⚠" "working" "◉" "done" "✓"} state "○")}))

(defn rail-summary [items]
  (let [counts (status-counts items)
        blocked (get counts :needs-you 0)
        working (get counts :running 0)]
    {:blocked blocked :working working
     :text (join " · " (remove nil? [(when (pos? blocked) (str "⚡" blocked " blocked"))
                                     (when (pos? working) (str "◉" working " active"))]))}))

(defn- project-key [it]
  (let [p (s (:project it))]
    (if (blank? p) "(no project)" p)))

(defn- count-tag [counts]
  (join " " (keep (fn [[k g]] (let [n (get counts k 0)] (when (> n 0) (str g n))))
                  [[:needs-you "⚡"] [:running "◉"] [:idle "○"] [:parked "⏸"]])))

(defn- created [it] (or (:created-seq it) 0))
(defn- best-status [xs] (apply min (map #(get status-rank (session-status %) 9) xs)))

(def triage-orders
  "Named orders for the :project rail. Each is a sort-key function."
  {:projects
   {:created (fn [xs] (- (apply max (map created xs))))    ;; newest session first
    :urgency (fn [xs] [(best-status xs) (apply min (map :seq xs))]) ;; NEEDS YOU first
    :name    (fn [xs] (lower (project-key (first xs))))}
   :sessions
   {:created (fn [it] (- (created it)))                    ;; newest first
    :opened  (fn [it] (created it))                        ;; oldest first
    :urgency (fn [it] [(get status-rank (session-status it) 9) (:seq it)])}})

(def default-triage-order {:projects :created :sessions :created})

(defn triage-order-fn
  "The sort-key function for `kind` (:projects or :sessions) in `opts`.
   Unknown names fall back to the default order."
  [kind opts]
  (let [o (get opts kind)
        named (get triage-orders kind)]
    (cond
      (fn? o) o
      (contains? named o) (get named o)
      :else (get named (get default-triage-order kind)))))

(defn valid-triage-order?
  "True when every key of `opts` names a known order or is a function."
  [opts]
  (and (map? opts)
       (every? (fn [[k v]] (and (contains? triage-orders k)
                                (or (fn? v) (contains? (get triage-orders k) v))))
               opts)))

(defn triage-layout
  "Order `items` for the rail in `mode`. Returns
   {:items [...] :groups [{:key :label :start :count}] :parked-count n}.
   Each returned item carries :group so the renderer can place headers.
   `opts` picks the :project mode orders (see `triage-orders`)."
  ([items mode] (triage-layout items mode default-triage-order))
  ([items mode opts]
  (let [live (vec (filter #(not= (session-status %) :archived)
                          (map-indexed (fn [i it] (assoc it :seq i)) (or items []))))
        parked (vec (filter #(= (session-status %) :parked) live))
        groups
        (cond
          (= mode :parked)
          (if (empty? parked) [] [[:parked (str "PARKED (" (count parked) ")") (by-urgency parked)]])

          (= mode :status)
          (vec (keep (fn [k]
                       (let [xs (by-urgency (filter #(= (session-status %) k) live))]
                         (when (seq xs) [k (str (get status-label k) " (" (count xs) ")") xs])))
                     [:needs-you :running :idle]))

          :else
          (let [proj-key (triage-order-fn :projects opts)
                sess-key (triage-order-fn :sessions opts)
                ;; Requests from people (invites, grants) stay on top; parked
                ;; sessions sink to the bottom of their project.
                proj-rank (fn [[_ xs]] [(if (some :notif? xs) 0 1) (proj-key xs) (apply min (map :seq xs))])
                sess-rank (fn [it] [(if (= (session-status it) :parked) 1 0) (sess-key it) (:seq it)])]
            (vec (map (fn [[pk xs]]
                        (let [tag (count-tag (status-counts xs))]
                          [pk (str pk (if (blank? tag) "" (str "  " tag))) (vec (sort-by sess-rank xs))]))
                      (sort-by proj-rank (group-by project-key live))))))
        out (reduce (fn [acc [k label xs]]
                      (-> acc
                          (update :groups conj {:key k :label label :start (count (:items acc)) :count (count xs)})
                          (update :items into (map #(assoc % :group k) xs))))
                    {:items [] :groups []}
                    groups)]
    (assoc out :parked-count (count parked)))))


;; ── Jump hints (g) ─────────────────────────────────────────────────────────
;; Every list in loom answers one question: which row is this? Pressing g folds
;; the list into its hints: each row lights the letter that names it, and that
;; letter goes there. A view supplies only its row labels; the keys, their
;; place in each label and the typed-prefix narrowing are decided here, so the
;; rail, the inbox, projects and the buffer list all jump the same way.
;;
;; Up to 26 rows get one letter each: the label's first letter if free, else
;; the first letter of another word in it, else any letter in it, else a free
;; letter shown as a badge. More rows share a first letter and add a second.

(def jump-alphabet "abcdefghijklmnopqrstuvwxyz")
(def ^:private jump-letters
  (set (map #(subs jump-alphabet % (+ % 1)) (range (count jump-alphabet)))))
(def ^:private jump-digits #{"0" "1" "2" "3" "4" "5" "6" "7" "8" "9"})

(defn- chars-of [v]
  (let [t (s v)] (mapv #(subs t % (+ % 1)) (range (count t)))))

(defn jump-candidates
  "Letters of `label` a hint may use, best first, each with its position:
   [{:key \"w\" :at 3 :initial? true} ...]."
  [label]
  (let [cs (chars-of (lower label))
        letter? (fn [i] (contains? jump-letters (nth cs i)))
        word? (fn [i] (or (letter? i) (contains? jump-digits (nth cs i))))
        initial? (fn [i] (or (= i 0) (not (word? (- i 1)))))
        idx (filter letter? (range (count cs)))
        ordered (concat (take 1 idx) (filter initial? idx) idx)]
    (reduce (fn [acc i]
              (if (some #(= (:key %) (nth cs i)) acc)
                acc
                (conj acc {:key (nth cs i) :at i :initial? (initial? i)})))
            [] ordered)))

(defn- jump-single
  "One letter per label (nil once the alphabet runs out)."
  [labels]
  (let [n (count labels)
        cands (mapv jump-candidates labels)
        free (mapv (fn [c] {:key c :at nil}) (chars-of jump-alphabet))
        pass (fn [state tier]
               (reduce (fn [st i]
                         (if (some? (nth (:out st) i))
                           st
                           (if-let [c (first (filter #(not (contains? (:used st) (:key %))) (tier i)))]
                             {:out (assoc (:out st) i {:key (:key c) :ats [(:at c)]})
                              :used (conj (:used st) (:key c))}
                             st)))
                       state (range n)))]
    (:out (-> {:out (vec (repeat n nil)) :used #{}}
              (pass (fn [i] (take 1 (nth cands i))))
              (pass (fn [i] (filter :initial? (nth cands i))))
              (pass (fn [i] (nth cands i)))
              (pass (fn [_] free))))))

(defn jump-hints
  "Hint per label, aligned with `labels`: {:key \"w\" :ats [3]} where :ats
   holds each key letter's position in the label (nil: not in it, show a
   badge). Keys are prefix-free, so a typed key names one row."
  [labels]
  (let [labels (mapv s (or labels []))
        n (count labels)]
    (if (<= n (count jump-alphabet))
      (jump-single labels)
      (let [cands (mapv jump-candidates labels)
            heads (mapv #(first %) cands)
            gkey (fn [i] (:key (nth heads i)))
            order (distinct (keep gkey (range n)))
            groups (group-by gkey (range n))
            spares (vec (filter #(not (contains? (set order) %)) (chars-of jump-alphabet)))
            ;; A first letter holds at most 26 rows; the rest, and rows with no
            ;; letter at all, move to letters no row starts with (shown as badges).
            cap (count jump-alphabet)
            split (reduce (fn [acc g]
                            (let [ms (vec (get groups g))]
                              (-> acc
                                  (update :out conj [g (vec (take cap ms)) true])
                                  (update :over into (drop cap ms)))))
                          {:out [] :over (vec (get groups nil))} order)
            overflow (map-indexed (fn [k ms] [(get spares k) (vec ms) false])
                                  (partition-all cap (:over split)))
            plan (filter #(some? (first %)) (concat (:out split) overflow))]
        (reduce (fn [out [g members own?]]
                  (let [g-at (fn [i] (when own? (:at (nth heads i))))]
                    (if (= 1 (count members))
                      (let [i (first members)] (assoc out i {:key g :ats [(g-at i)]}))
                      (let [sub (jump-single (mapv #(nth labels %) members))]
                        (reduce (fn [o [j i]]
                                  (if-let [h (nth sub j)]
                                    (assoc o i {:key (str g (:key h)) :ats [(g-at i) (first (:ats h))]})
                                    o))
                                out (map-indexed vector members))))))
                (vec (repeat n nil)) plan)))))

(defn jump-step
  "Letters typed so far against `hints`: {:hit i} when they name one row,
   {:narrow [i ...]} while they begin several keys, {:miss true} otherwise."
  [hints typed]
  (let [t (lower typed)
        live (vec (keep-indexed (fn [i h] (when (and h (starts-with? (:key h) t)) i)) (or hints [])))
        exact (first (filter #(= (:key (nth hints %)) t) live))]
    (cond
      (some? exact) {:hit exact}
      (seq live) {:narrow live}
      :else {:miss true})))


;; ── Inbox: threads, assignment and the session a thread starts ───────────────

;; Station sends `created` as epoch-millisecond strings; fixtures and older
;; payloads use ISO-8601 UTC. Both become epoch ms.

(defn- days-from-civil [y m d]
  (let [y (if (<= m 2) (- y 1) y)
        era (quot (if (>= y 0) y (- y 399)) 400)
        yoe (- y (* era 400))
        doy (+ (quot (+ (* 153 (mod (+ m 9) 12)) 2) 5) (- d 1))
        doe (+ (* yoe 365) (quot yoe 4) (- (quot yoe 100)) doy)]
    (+ (* era 146097) doe -719468)))

(defn time-ms [v]
  (let [t (trim (s v))]
    (cond
      (int? v) v
      (blank? t) 0
      (re-matches #"[0-9]+" t) (parse-long t)
      (and (>= (count t) 19) (= (subs t 10 11) "T"))
      (let [n (fn [a b] (parse-long (subs t a b)))]
        (+ (* (days-from-civil (n 0 4) (n 5 7) (n 8 10)) day-ms)
           (* (n 11 13) 3600000) (* (n 14 16) 60000) (* (n 17 19) 1000)))
      :else 0)))

(defn age-short
  "Compact age of `ts-ms` at `now`: 42s, 5m, 3h, 2d, 6w."
  [ts-ms now]
  (let [t (or ts-ms 0)]
    (if (<= t 0)
      ""
      (let [sec (max 0 (quot (- now t) 1000))]
        (cond
          (< sec 60) (str sec "s")
          (< sec 3600) (str (quot sec 60) "m")
          (< sec 86400) (str (quot sec 3600) "h")
          (< sec (* 14 86400)) (str (quot sec 86400) "d")
          :else (str (quot sec (* 7 86400)) "w"))))))

(defn message-author
  "Who wrote `m`, seen from `me`: an agent session writing under my account
   only to me is the agent reporting (named by its harness); writing to anyone
   else it speaks for me."
  [m me]
  (let [sender (s (get m "sender"))
        o (get m "origin")
        agent? (and (map? o) (= "agent" (s (get o "kind"))))
        rcpts (map s (or (get m "recipients") []))
        to-me-only? (and (seq rcpts) (every? #(= % me) rcpts))]
    (if (and agent? (= sender me) to-me-only?)
      {:who (let [h (s (get o "harness"))] (if (blank? h) "agent" h)) :mine? false :agent? true}
      {:who sender :mine? (and (not (blank? me)) (= sender me)) :agent? agent?})))

(defn initials [who]
  (let [w (trim (s who))]
    (if (blank? w) "··" (String/upcase (subs w 0 (min 2 (count w)))))))

(defn- counterpart
  "The person or agent on the other side of a thread: the latest author who
   is not me, else whoever I wrote to, else me (a note to self)."
  [ms me]
  (or (first (keep #(let [a (message-author % me)] (when-not (:mine? a) (:who a))) (reverse ms)))
      (first (remove #(or (blank? %) (= % me)) (map s (mapcat #(or (get % "recipients") []) ms))))
      "you"))

(defn thread-messages
  "Full messages of thread `tid`, oldest first."
  [messages tid]
  (vec (sort-by #(time-ms (get % "created"))
                (filter #(= tid (s (or (get % "thread") (get % "id")))) (or messages [])))))

(defn inbox-threads
  "Station messages grouped into threads, each carrying its project
   assignment, the copilot's proposal, linked sessions and who has the move.
   ctx: {:me user :handled-ids #{tid} :snoozed {tid until-ms}}."
  ([messages opts assignments sessions] (inbox-threads messages opts assignments sessions {}))
  ([messages opts assignments sessions ctx]
   (let [threads (tailnet-sync/group-inbox-threads messages opts)
         by-thread (group-by #(s (:station-thread %)) (or sessions []))
         raw-by-thread (group-by #(s (or (get % "thread") (get % "id"))) (or messages []))
         me (s (:me ctx))
         handled (or (:handled-ids ctx) #{})
         snoozed (or (:snoozed ctx) {})]
     (mapv (fn [th]
             (let [tid (s (:id th))
                   a (get assignments tid)
                   ms (vec (sort-by #(time-ms (get % "created")) (get raw-by-thread tid [])))
                   latest (last ms)
                   la (message-author latest me)]
               (assoc th
                      :project (s (get a "project"))
                      :assigned-by (s (get a "by"))
                      :brief (s (get a "brief"))
                      :draft-prompt (s (get a "prompt"))
                      :ask (s (get a "ask"))
                      :action (s (get a "action"))
                      :reply-draft (s (get a "reply"))
                      :sessions (vec (get by-thread tid []))
                      :who (counterpart ms me)
                      :last-who (if (:mine? la) "you" (:who la))
                      :last-mine? (boolean (:mine? la))
                      :last-body (s (get latest "body"))
                      :updated-ms (time-ms (get latest "created"))
                      :handled? (contains? handled tid)
                      :snoozed-until (or (get snoozed tid) 0))))
           threads))))

;; ── Inbox board: whose move it is ────────────────────────────────────────────
;; A thread is in one lane. YOUR MOVE: someone else spoke last. RUNNING: an
;; agent session works on it. WAITING ON THEM: you spoke last. Anything quiet
;; for a week, snoozed or handled folds into one line at the bottom.

(def quiet-ms (* 7 day-ms))
(def open-lanes [:your-move :running :waiting])
(def folded-lanes [:snoozed :quiet :done])
(def lane-label {:your-move "YOUR MOVE" :running "RUNNING" :waiting "WAITING ON THEM"
                 :snoozed "SNOOZED" :quiet "QUIET · 7d+" :done "HANDLED"})

(defn thread-lane [th now]
  (cond
    (:handled? th) :done
    (seq (:sessions th)) :running
    (> (or (:snoozed-until th) 0) now) :snoozed
    (and (> (or (:updated-ms th) 0) 0) (> (- now (:updated-ms th)) quiet-ms)) :quiet
    (:last-mine? th) :waiting
    :else :your-move))

(def action-label {"agent" "run agent" "reply" "reply" "fyi" "fyi · done"})

(defn proposal
  "What the copilot proposes for a thread, or nil before it has read it.
   Assignments from before proposals existed count as an agent run."
  [th]
  (let [act (s (:action th))
        act (cond (contains? action-label act) act
                  (not (blank? (:draft-prompt th))) "agent"
                  :else "")]
    (when-not (blank? act)
      (let [proj (s (:project th))]
        {:action act
         :ask (if (blank? (:ask th)) (s (:brief th)) (s (:ask th)))
         :project proj
         :prompt (s (:draft-prompt th))
         :reply (s (:reply-draft th))
         :chip (str "✦ " (get action-label act)
                    (if (and (= act "agent") (not (blank? proj))) (str " → " proj) ""))}))))

(defn needs-answer?
  "⚡: an actual ask waiting on you, not merely an unclaimed task."
  [th]
  (and (= (:lane th) :your-move)
       (let [act (s (:action th))]
         (if (contains? action-label act)
           (not= act "fyi")
           (or (and (= (:kind th) "task") (not (:claimed? th)))
               (String/contains? (s (:last-body th)) "?"))))))

(defn inbox-board
  "Lay threads out in lanes. Returns {:items [...] :groups [{:key :label :start
   :count}] :folded {lane n}}; folded lanes join :items only when `show-folded?`."
  [threads now show-folded?]
  (let [laned (map (fn [th] (let [t (assoc th :lane (thread-lane th now))]
                              (assoc t :ask? (needs-answer? t))))
                   (or threads []))
        by-lane (group-by :lane laned)
        order (fn [xs] (sort-by (fn [t] [(if (:ask? t) 0 1) (- (or (:updated-ms t) 0))]) xs))
        lanes (if show-folded? (concat open-lanes folded-lanes) open-lanes)
        out (reduce (fn [acc k]
                      (let [xs (order (get by-lane k []))]
                        (if (empty? xs)
                          acc
                          (-> acc
                              (update :groups conj {:key k :start (count (:items acc)) :count (count xs)
                                                    :label (str (get lane-label k) " · " (count xs))})
                              (update :items into xs)))))
                    {:items [] :groups []}
                    lanes)]
    (assoc out :folded (into {} (keep (fn [k] (let [n (count (get by-lane k []))] (when (> n 0) [k n])))
                                      folded-lanes)))))

(defn fold-text [folded]
  (join " · " (keep (fn [k] (when-let [n (get folded k)]
                              (str n " " (lower (first (String/split (get lane-label k) " "))))))
                    folded-lanes)))

(defn thread-mark [th]
  (cond
    (some #(= "working" (s (:state %))) (:sessions th)) "◉"
    (seq (:sessions th)) "▶"
    (:ask? th) "⚡"
    (:unread? th) "•"
    :else " "))

(defn thread-subline
  "Second rail line: the copilot's proposal when there is one, else the
   latest message and who wrote it."
  [th]
  (let [p (proposal th)
        n (or (:message-count th) 1)
        body (trim (join " " (remove blank? (map trim (String/split (s (:last-body th)) "\n")))))]
    (cond
      (and p (not= (:lane th) :running)) (str (:chip p) (if (blank? (:ask p)) "" (str " · " (:ask p))))
      :else (str (if (> n 1) (str "·" n " ") "") (:last-who th) ": " body))))

(defn thread-row-text
  "One-line plain rendering of a thread row (logs and tests)."
  [th now]
  (str (thread-mark th) " " (initials (:who th)) " " (:title th) "  " (age-short (:updated-ms th) now)))

(def snooze-presets [["h" "3 hours" (* 3 3600000)] ["t" "tomorrow" day-ms] ["w" "next week" (* 7 day-ms)]])

(defn snooze-until [now k]
  (when-let [p (first (filter #(= (first %) k) snooze-presets))]
    (+ now (nth p 2))))

(defn match-project
  "Resolve a free-text project name (from the copilot or a topic) to a known
   project: exact name, then name contained in the text, then text in name."
  [projects txt]
  (let [t (lower txt)
        ps (or projects [])]
    (when-not (blank? t)
      (or (first (filter #(= t (lower (:name %))) ps))
          (first (sort-by #(- (count (s (:name %))))
                          (filter #(and (>= (count (s (:name %))) 3) (String/contains? t (lower (:name %)))) ps)))
          (first (filter #(String/contains? (lower (:name %)) t) ps))))))

(defn assignment-from-copilot
  "Normalise a copilot reply {\"project\" \"brief\" \"draft_prompt\" \"ask\"
   \"action\" \"reply\"} against the known projects; nil project when nothing
   matches, and an unknown action when the copilot names none of ours."
  [reply projects]
  (let [p (match-project projects (get reply "project"))
        act (lower (trim (s (get reply "action"))))]
    {"project" (if p (:name p) "")
     "path" (if p (s (:path p)) "")
     "brief" (s (get reply "brief"))
     "prompt" (s (get reply "draft_prompt"))
     "ask" (s (get reply "ask"))
     "action" (if (contains? action-label act) act "")
     "reply" (s (get reply "reply"))
     "by" "copilot"}))

(defn session-prompt
  "Opening prompt for an agent session started from a thread."
  [th]
  (let [draft (s (:draft-prompt th))]
    (str "Station thread " (:id th) " from " (:sender th) " (topic " (:topic th) "): \"" (:title th) "\". "
         (if (blank? draft) "Read the thread and do what it asks." draft)
         " Read it with the work_inbox tool (thread " (:id th) "), claim it, and reply there with work_send when done.")))

;; ── Keyboard: kitty keyboard protocol to legacy bytes ────────────────────────
;; The client asks the terminal to disambiguate keys (CSI > 1 u) so Shift+Esc
;; is distinguishable from Esc. Everything else is folded back into the legacy
;; bytes the rest of loom-mux and every PTY expect. Shift+Esc stays as the
;; token below.

(def shift-esc "\u001b[27;2u")

;; Code points 32..126 and 1..31, indexable by code (no char-from-code builtin).
(def ^:private printable " !\"#$%&'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_`abcdefghijklmnopqrstuvwxyz{|}~")
(def ^:private controls "\u0001\u0002\u0003\u0004\u0005\u0006\u0007\u0008\u0009\u000a\u000b\u000c\u000d\u000e\u000f\u0010\u0011\u0012\u0013\u0014\u0015\u0016\u0017\u0018\u0019\u001a\u001b\u001c\u001d\u001e\u001f")
(defn- char-from-code [code]
  (cond
    (and (>= code 32) (< code 127)) (subs printable (- code 32) (- code 31))
    (and (>= code 1) (< code 32)) (subs controls (- code 1) code)
    :else nil))

(defn- legacy-key [code mods]
  (let [shift? (pos? (bit-and mods 1))
        alt? (pos? (bit-and mods 2))
        ctrl? (pos? (bit-and mods 4))
        base (cond
               (and (= code 27) shift? (not alt?) (not ctrl?)) nil
               (= code 27) "\u001b"
               (= code 13) "\r"
               (= code 9) (if shift? "\u001b[Z" "\t")
               (= code 127) "\u007f"
               (and ctrl? (>= code 97) (<= code 122)) (char-from-code (- code 96))
               (and ctrl? (>= code 64) (<= code 95)) (char-from-code (- code 64))
               (and (>= code 32) (< code 127))
               (let [c (char-from-code code)] (if shift? (String/upcase c) c))
               :else :unknown)]
    (cond
      (nil? base) shift-esc
      (= base :unknown) nil
      alt? (str "\u001b" base)
      :else base)))

(defn- digit? [c] (and (>= (compare c "0") 0) (<= (compare c "9") 0)))

(defn- parse-csi-u
  "At index i (pointing at ESC [), parse ESC [ code [: alt] [; mods [: ev]] u.
   Returns {:end j :code n :mods m} or nil."
  [text i]
  (let [n (count text)]
    (loop [j (+ i 2) field 0 sub false code "" mods ""]
      (if (>= j n)
        nil
        (let [c (subs text j (+ j 1))]
          (cond
            (digit? c) (cond
                         sub (recur (+ j 1) field sub code mods)
                         (= field 0) (recur (+ j 1) field sub (str code c) mods)
                         (= field 1) (recur (+ j 1) field sub code (str mods c))
                         :else nil)
            (= c ":") (recur (+ j 1) field true code mods)
            (= c ";") (if (< field 1) (recur (+ j 1) (+ field 1) false code mods) nil)
            (= c "u") (when-not (blank? code)
                        {:end (+ j 1)
                         :code (parse-long code)
                         :mods (bit-and (- (if (blank? mods) 1 (parse-long mods)) 1) 63)})
            :else nil))))))

(def ^:private csi-key-finals #{"A" "B" "C" "D" "E" "F" "H" "P" "Q" "R" "S" "~"})

(defn- parse-csi-mod-key
  "At index i (pointing at ESC [), parse a modified cursor / function key,
   ESC [ code ; mods [: ev] final, with final one of A-F, H, P-S or ~.
   Under the kitty protocol a terminal reports Caps/Num Lock in those mods
   (Num Lock alone makes → arrive as ESC [ 1 ; 129 C). Returns the key with
   the lock bits dropped: the plain legacy form when no modifier is left.
   Returns {:end j :rep str} or nil."
  [text i]
  (let [n (count text)]
    (loop [j (+ i 2) field 0 sub false code "" mods ""]
      (if (>= j n)
        nil
        (let [c (subs text j (+ j 1))]
          (cond
            (digit? c) (cond
                         sub (recur (+ j 1) field sub code mods)
                         (= field 0) (recur (+ j 1) field sub (str code c) mods)
                         :else (recur (+ j 1) field sub code (str mods c)))
            (= c ":") (if (= field 1) (recur (+ j 1) field true code mods) nil)
            (= c ";") (if (and (= field 0) (not (blank? code))) (recur (+ j 1) 1 false code mods) nil)
            (contains? csi-key-finals c)
            (when (and (= field 1) (not (blank? mods)))
              (let [m (bit-and (- (parse-long mods) 1) 63)
                    rep (cond
                          (> m 0) (str "\u001b[" code ";" (+ m 1) c)
                          (= c "~") (str "\u001b[" code "~")
                          (contains? #{"P" "Q" "R" "S"} c) (str "\u001bO" c)
                          (= code "1") (str "\u001b[" c)
                          :else (str "\u001b[" code c))]
                {:end (+ j 1) :rep rep}))
            :else nil))))))

(defn decode-keys
  "Translate kitty key reports in `text` to legacy bytes: CSI-u keys, and
   lock bits on modified cursor / function keys. Other bytes pass through
   untouched."
  [text]
  (let [t (s text)
        n (count t)]
    (if (not (or (String/contains? t "u") (String/contains? t ";")))
      t
      (loop [i 0 out ""]
        (if (>= i n)
          out
          (let [csi? (and (< (+ i 2) n) (= (subs t i (+ i 2)) "\u001b["))
                hit (when csi? (parse-csi-u t i))
                rep (when hit (legacy-key (:code hit) (:mods hit)))
                mk (when (and csi? (not (and hit (some? rep)))) (parse-csi-mod-key t i))]
            (cond
              (and hit (some? rep)) (recur (:end hit) (str out rep))
              (some? mk) (recur (:end mk) (str out (:rep mk)))
              :else (recur (+ i 1) (str out (subs t i (+ i 1)))))))))))

(defn shift-esc? [raw]
  (or (= raw shift-esc) (= raw "\u001b[27;2;27~")))
