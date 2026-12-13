;; Loomux jobs — pure suite for the org side (no daemon, no PTY).
;;
;; Run with:
;;   test/run-org-jobs.sh

(ns stellar.test.org-jobs-suite
  (:require [stellar.core.org-jobs :as oj]))

(def *passed* (atom 0))
(def *failed* (atom 0))

(defn check! [ok? label]
  (if ok?
    (swap! *passed* + 1)
    (do (swap! *failed* + 1)
        (println (str "  [FAIL] " label)))))

(def doc-text
  (str "#+title: Jobs\n"
       "#+TODO: ACTIVE PAUSED | OFF\n"
       "#+PROPERTY: AGENT claude\n"
       "#+PROPERTY: MAX_LIVE 2\n"
       "#+FILETAGS: :read_only:\n"
       "#+MACRO: owner Othman\n"
       "\n"
       "Notes before the first heading are ignored.\n"
       "\n"
       "* ACTIVE [#A] Review PRs on enchant                 :review:\n"
       "  :PROPERTIES:\n"
       "  :SOURCE:   github-prs\n"
       "  :REPO:     enchant-lang/enchant\n"
       "  :MATCH:    author_association={OWNER\\|MEMBER\\|COLLABORATOR}-draft\n"
       "  :MAX_LIVE: 1\n"
       "  :END:\n"
       "\n"
       "  Review PR #{{{number}}} \"{{{title}}}\" on {{{property(REPO)}}} for {{{owner}}}.\n"
       "\n"
       "  - [ ] TL;DR\n"
       "** Second opinion                                   :codex:\n"
       "   Challenge it.\n"
       "\n"
       "* PAUSED Research watch\n"
       "  SCHEDULED: <2026-12-12 Sat 06:00 ++1d>\n"
       "  :PROPERTIES:\n"
       "  :EFFORT: 0:20\n"
       "  :END:\n"
       "  :LOGBOOK:\n"
       "  - State \"PAUSED\" from \"ACTIVE\" [2026-12-11 Fri 20:00]\n"
       "  :END:\n"
       "  Five items at most.\n"
       "\n"
       "* Ideas\n"
       "  Not a job: no keyword.\n"))

(defn doc-tests! []
  (let [d (oj/parse-doc doc-text)
        [a b] (:jobs d)]
    (check! (= 2 (count (:jobs d))) "only headings with a TODO keyword are jobs")
    (check! (= ["Ideas"] (:notes d)) "other headings are notes")
    (check! (= "ACTIVE" (:state a)) "state keyword")
    (check! (:active? a) "first keyword means active")
    (check! (not (:active? b)) "PAUSED is not active")
    (check! (= "A" (:priority a)) "priority cookie")
    (check! (= "Review PRs on enchant" (:title a)) "title without keyword, priority, tags")
    (check! (= "review-prs-on-enchant" (:id a)) "id is the title's slug")
    (check! (= #{"read_only" "review"} (set (:tags a))) "FILETAGS inherit")
    (check! (= "claude" (get-in a [:props "AGENT"])) "#+PROPERTY defaults inherit")
    (check! (= "1" (get-in a [:props "MAX_LIVE"])) "own property overrides the default")
    (check! (= "github-prs" (get-in a [:props "SOURCE"])) "property drawer")
    (check! (String/contains? (:body a) "Review PR #{{{number}}}") "body is the prompt")
    (check! (not (String/contains? (:body a) ":PROPERTIES:")) "drawer is not in the body")
    (check! (not (String/contains? (:body a) "Challenge it")) "child headings are not in the body")
    (check! (= ["Second opinion"] (:children a)) "children are listed")
    (check! (starts-with? (:body a) "Review PR") "body is dedented")
    (check! (= 16 (count (:revision a))) "revision is a short hash of the source")
    (check! (not= (:revision a) (:revision b)) "each job has its own revision")
    (check! (= "Five items at most." (:body b)) "logbook drawer stays out of the body")
    (check! (= {:y 2026 :m 12 :d 12 :h 6 :mi 0 :repeat {:kind "++" :n 1 :unit "d"}} (:scheduled b))
            "SCHEDULED with a repeater")
    (check! (= "0:20" (get-in b [:props "EFFORT"])) "effort property")
    (check! (empty? (oj/job-problems a ["github-prs"] ["claude"])) "a well-formed job has no problems")
    (check! (= 1 (count (oj/job-problems a ["schedule"] ["claude"]))) "unknown source is a problem")
    (check! (empty? (oj/job-problems b [] ["claude"])) "a scheduled job needs no source")
    (check! (= "Othman" (get (:macros d) "owner")) "#+MACRO definitions")))

(defn todo-tests! []
  (check! (= {:todo ["TODO" "NEXT"] :done ["DONE"]} (oj/parse-todo-line "TODO NEXT | DONE")) "todo with bar")
  (check! (= {:todo ["TODO"] :done ["DONE"]} (oj/parse-todo-line "TODO DONE")) "last word is done without bar")
  (check! (= {:todo ["TODO"] :done ["DONE"]} (oj/parse-todo-line "TODO(t) | DONE(d!)")) "fast-access keys are dropped"))

(defn macro-tests! []
  (let [ctx {:vars {"number" "142" "title" "Fix it"}
             :macros {"owner" "Othman" "greet" "hi $1 and $2"}
             :props {"REPO" "enchant-lang/enchant"}
             :keywords {"TITLE" "Jobs"}}]
    (check! (= "PR 142: Fix it" (oj/expand-macros "PR {{{number}}}: {{{title}}}" ctx)) "variables")
    (check! (= "on enchant-lang/enchant" (oj/expand-macros "on {{{property(REPO)}}}" ctx)) "property macro")
    (check! (= "in Jobs" (oj/expand-macros "in {{{keyword(TITLE)}}}" ctx)) "keyword macro")
    (check! (= "hi a and b" (oj/expand-macros "{{{greet(a, b)}}}" ctx)) "#+MACRO with arguments")
    (check! (= "x {{{nope}}} y" (oj/expand-macros "x {{{nope}}} y" ctx)) "unknown macros stay visible")))

(def pr-owner {:tags [] :facts {"author_association" "OWNER" "number" 142 "author" "timinou"}})
(def pr-draft {:tags ["draft"] :facts {"author_association" "MEMBER"}})
(def pr-stranger {:tags [] :facts {"author_association" "CONTRIBUTOR"}})

(defn match-tests! []
  (let [m "author_association={OWNER\\|MEMBER\\|COLLABORATOR}-draft"]
    (check! (oj/match? m pr-owner) "trusted author matches")
    (check! (not (oj/match? m pr-draft)) "-draft excludes drafts")
    (check! (not (oj/match? m pr-stranger)) "an outside contributor does not match"))
  (check! (oj/match? "" pr-stranger) "blank matches everything")
  (check! (oj/match? "number>100" pr-owner) "numeric comparison")
  (check! (not (oj/match? "number<100" pr-owner)) "numeric comparison, false")
  (check! (oj/match? "author=\"timinou\"" pr-owner) "string equality")
  (check! (oj/match? "author<>\"bob\"" pr-owner) "string inequality")
  (check! (oj/match? "draft|author=\"timinou\"" pr-owner) "OR groups")
  (check! (oj/match? "+draft" pr-draft) "+tag")
  (check! (not (oj/match? "-draft" pr-draft)) "-tag")
  (check! (oj/match? "AUTHOR=\"timinou\"" pr-owner) "property names are case-insensitive")
  (check! (= (oj/parse-match "-draft") (oj/parse-match "-draft") [[{:neg? true :tag "draft"}]])
          "parse-match is stable across calls")
  (dotimes [_ 3] (check! (not (oj/match? "-draft" pr-draft)) "repeated match stays false")))

(defn time-tests! []
  (check! (= 0 (oj/days-from-civil 1970 1 1)) "epoch day")
  (check! (= [2026 12 12] (oj/civil-from-days (oj/days-from-civil 2026 12 12))) "civil round trip")
  (check! (= [2024 2 29] (oj/civil-from-days (oj/days-from-civil 2024 2 29))) "leap day round trip")
  (let [ts (oj/parse-timestamp "<2026-12-12 Sat 06:00 ++1d>")
        base (oj/stamp->local-ms ts)]
    (check! (= "Sat" (:dow (oj/local-parts base))) "weekday")
    (check! (= "[2026-12-12 Sat 06:00]" (oj/org-stamp base)) "org stamp")
    (check! (= "20261212-0600" (oj/compact-stamp base)) "compact stamp")
    (check! (nil? (oj/latest-occurrence ts (- base 1))) "not yet due")
    (check! (= base (oj/latest-occurrence ts base)) "due at its time")
    (check! (= (+ base (* 3 oj/day-ms)) (oj/latest-occurrence ts (+ base (* 3 oj/day-ms) 5000)))
            "a repeater gives only the latest occurrence")
    (check! (= (+ base (* 2 oj/day-ms)) (oj/latest-occurrence ts (+ base (* 3 oj/day-ms) -1)))
            "the day before is still yesterday's occurrence"))
  (let [ts (oj/parse-timestamp "<2026-01-31 Sat 09:00 +1m>")]
    (check! (some? (oj/latest-occurrence ts (oj/stamp->local-ms {:y 2026 :m 3 :d 15 :h 0 :mi 0})))
            "monthly repeater"))
  (check! (nil? (:repeat (oj/parse-timestamp "<2026-12-12 Sat>"))) "no repeater")
  (check! (= 0 (:h (oj/parse-timestamp "<2026-12-12 Sat>"))) "date-only is midnight")
  (check! (= (* 15 oj/minute-ms) (oj/parse-duration "15m")) "15m")
  (check! (= (* 2 oj/hour-ms) (oj/parse-duration "2h")) "2h")
  (check! (nil? (oj/parse-duration "soon")) "unreadable duration")
  (check! (= (* 45 oj/minute-ms) (oj/parse-effort "0:45")) "effort")
  (check! (oj/in-hours? "20:00-07:00" (* 60 23)) "inside a window across midnight")
  (check! (oj/in-hours? "20:00-07:00" (* 60 3)) "after midnight")
  (check! (not (oj/in-hours? "20:00-07:00" (* 60 12))) "outside the window")
  (check! (oj/in-hours? "09:00-17:00" (* 60 10)) "a day window")
  (check! (oj/in-hours? "" 0) "no window means always"))

(defn run-tests! []
  (let [facts [{"t" 1000 "a" "state" "v" "RUNNING" "from" "QUEUED"}
               {"t" 2000 "a" "session" "v" "t14"}
               {"t" 3000 "a" "state" "v" "REVIEW" "from" "RUNNING"}]
        report (str "#+title: PR #142 — fix\n:PROPERTIES:\n:VERDICT: changes-requested\n:END:\n"
                    "* TL;DR\nIt retries forever.\n* Findings\n** TODO [#A] Unbounded retry\n")
        run {:job "review-prs" :key "enchant#142@9f3c2e1" :revision "abc" :title "PR #142 — fix"
             :priority "A" :tags ["review"] :created 0}
        org (oj/render-run-org run facts report 0)]
    (check! (= "REVIEW" (oj/run-state facts)) "state is the last state fact")
    (check! (= "QUEUED" (oj/run-state [])) "a run with no facts is queued")
    (check! (= "t14" (oj/fact-value facts "session")) "fact value")
    (check! (String/contains? org "* REVIEW [#A] PR #142 — fix  :review:") "run heading")
    (check! (String/contains? org ":VERDICT: changes-requested") "verdict lifted from the report")
    (check! (String/contains? org "- State \"REVIEW\" from \"RUNNING\"") "logbook state change")
    (check! (< (index-of org "\"REVIEW\" from") (index-of org "\"RUNNING\" from")) "logbook newest first")
    (check! (String/contains? org "** TL;DR") "report demoted under the run")
    (check! (String/contains? org "*** TODO [#A] Unbounded retry") "findings stay TODO headings")
    (check! (= "changes-requested" (get-in (oj/report-meta report) [:props "VERDICT"])) "report meta")
    (check! (= "20261212-0600--enchant-142-9f3c2e1"
               (oj/run-dir-name (oj/stamp->local-ms {:y 2026 :m 12 :d 12 :h 6 :mi 0}) "enchant#142@9f3c2e1"))
            "run folder name")
    (let [runs [{:state "RUNNING" :title "B" :job "j" :created 1 :report "" :facts []}
                {:state "REVIEW" :title "A" :job "j" :created 2 :report report :facts facts :priority "A"}
                {:state "DISMISSED" :title "C" :job "j" :created 3 :report "" :facts []}]
          ag (oj/render-agenda runs 0 0)]
      (check! (= ["A" "B"] (map :title (oj/agenda-runs runs))) "agenda: review first, terminal runs hidden")
      (check! (String/contains? ag "1 to review · 1 running") "agenda summary")
      (check! (String/contains? ag "** TL;DR") "agenda inlines the report")
      (check! (not (String/contains? ag "* DISMISSED")) "dismissed runs leave the agenda"))))

(defn fill-tests! []
  (let [txt (str "* A heading that is quite long and must never be wrapped by the filler at all\n"
                 "This paragraph has enough words that it must wrap at twenty columns.\n"
                 "- a list item that also wraps nicely with a hanging indent\n"
                 "| a | table | row | that | is | long | stays |\n"
                 "#+begin_src diff\n- a very long line inside a source block stays as it is\n#+end_src\n")
        out (oj/fill-org txt 20)
        ls (String/split out "\n")]
    (check! (String/contains? out "* A heading that is quite long and must never be wrapped") "headings are not wrapped")
    (check! (every? #(<= (count %) 20) (take 4 (rest ls))) "prose wraps to width")
    (check! (some #(starts-with? % "  ") ls) "list items get a hanging indent")
    (check! (String/contains? out "| a | table | row | that | is | long | stays |") "tables are not wrapped")
    (check! (String/contains? out "- a very long line inside a source block stays as it is") "blocks are not wrapped")))

(defn slug-tests! []
  (check! (= "review-prs-on-enchant" (oj/slug "Review PRs on enchant")) "slug")
  (check! (= "enchant-142-9f3c2e1" (oj/slug "enchant#142@9f3c2e1")) "slug of a key"))


(defn agenda-roundtrip-tests! []
  (let [report (str "#+title: PR #7 — fix\n:PROPERTIES:\n:VERDICT: comment\n:END:\n\n* TL;DR\nIt works.\n* Findings\n** TODO [#B] A thing\n")
        r {:state "REVIEW" :title "PR #7 — fix" :job "review-prs" :created 1 :dir "/runs/a" :report report :facts [] :priority "A"}
        q {:state "RUNNING" :title "PR #8" :job "review-prs" :created 2 :dir "/runs/b" :report "" :facts []}
        ag (oj/render-agenda [r q] 0 0)
        written {"/runs/a" (oj/agenda-entry-body r)}
        es (oj/agenda-entries ag)]
    (check! (String/contains? ag ":review_prs:") "agenda tags are valid Org tags")
    (check! (String/contains? ag "#+TODO: TODO NEXT | DONE") "agenda declares the findings' TODO states")
    (check! (= ["REVIEW" "RUNNING"] (mapv :state es)) "entries read back with their states")
    (check! (= "/runs/a" (:run (first es))) "entries carry their run folder")
    (check! (= (oj/agenda-entry-body r) (:body (first es))) "entry body reads back as written")
    (check! (empty? (oj/agenda-actions ag [r q] written)) "an untouched agenda asks for nothing")
    (let [ag2 (String/replace ag "* REVIEW [#A] PR #7" "* DISMISSED [#A] PR #7")]
      (check! (= [{:do :dismiss :run "/runs/a"}] (oj/agenda-actions ag2 [r q] written)) "DISMISSED dismisses"))
    (let [ag2 (String/replace ag "* REVIEW [#A] PR #7" "* PUBLISHED [#A] PR #7")]
      (check! (= [{:do :publish :run "/runs/a"}] (oj/agenda-actions ag2 [r q] written)) "PUBLISHED publishes"))
    (let [ag2 (String/replace ag "It works." "It works, mostly.")
          acts (oj/agenda-actions ag2 [r q] written)]
      (check! (= [:report] (mapv :do acts)) "a text edit rewrites the report")
      (let [nr (oj/report-with-body report (:body (first acts)))]
        (check! (String/contains? nr ":VERDICT: comment") "the report keeps its header")
        (check! (String/contains? nr "* TL;DR\nIt works, mostly.") "the edited text is promoted back")
        (check! (String/contains? nr "** TODO [#B] A thing") "nested headlines come back one level up")))
    (let [ag2 (String/replace ag "* RUNNING PR #8" "* DISMISSED PR #8")]
      (check! (empty? (oj/agenda-actions ag2 [r q] written)) "only runs in REVIEW react to edits"))))

(doc-tests!)
(agenda-roundtrip-tests!)
(todo-tests!)
(macro-tests!)
(match-tests!)
(time-tests!)
(run-tests!)
(fill-tests!)
(slug-tests!)

(println (str "org-jobs: " @*passed* " passed, " @*failed* " failed"))
(when (> @*failed* 0) (ec.sys/exit 1))
