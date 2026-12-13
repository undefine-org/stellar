;; Stellar review MCP. Only the host chooses the repository, revisions and
;; allowed operations. Model shell commands run in the leased guest.
(ns review (:require [ecvm.workspace :as c] [clojure.string :as str]))

(defn check [ok message] (when-not ok (throw message)))
(defn words [s] (vec (remove str/blank? (str/split s #"\s+"))))
(defn read-json [file] (ec.data.codec.json/decode (ec.io.fs/read file)))

(defn target [run repo]
  (let [v (get run "vars") number (get v "number")]
    (check (and (= "github-prs" (get run "source")) (= repo (get v "repo"))
                (re-matches #"[A-Za-z0-9_-]+/[A-Za-z0-9_-][A-Za-z0-9_.-]*" repo)
                (re-matches #"[1-9][0-9]*" number)
                (every? #(re-matches #"[a-f0-9]{40}" (get v %)) ["head_sha" "base_sha"]))
           "Invalid or changed PR target")
    {:endpoint (str "repos/" repo "/pulls/" number) :head (get v "head_sha") :base (get v "base_sha")}))

(defn launch! [{:keys [head base packages]}]
  (let [task (str "sh review-setup " head " " base)
        id (first (c/api {:op "launch" :task task :packages (into ["git" "ripgrep"] packages)}))]
    (c/wait-for 900
      (fn []
        (let [row (first (filter #(= id (get % "id")) (c/api {:op "list"})))]
          (when (#{"ready" "failed"} (get row "state"))
            (check (= 0 (get row "exit")) "Guest checkout failed")
            id))))))

(defn digest [text] (str/lower-case (binary/encode_hex (ec.io.crypto/sha256 text))))

(defn decision [fd]
  (loop [buf "" tries 0]
    (check (and (< tries 200) (< (count buf) 8192)) "Authorization timeout")
    (if (seq (:fds (ec.pty/poll [] [fd] 25)))
      (let [chunk (ec.unix/read fd 8192)]
        (check (not= :eof chunk) "Connection closed")
        (let [line (str buf (or chunk ""))]
          (if (str/includes? line "\n") (ec.data.codec.json/decode line)
              (recur line (inc tries)))))
      (recur buf (inc tries)))))

(defn authorize! [{:keys [socket request]} action text]
  (let [fd (ec.unix/try-connect socket)]
    (check fd "Cannot connect")
    (try
      (ec.unix/write fd (str (ec.data.codec.json/encode (assoc request "action" action "digest" (digest text))) "\n"))
      (let [response (decision fd)]
        (check (= true (get response "ok")) (get response "error" "Denied")))
      (finally (ec.unix/close fd)))))

(defn shell! [{:keys [machine packages] :as ctx} command]
  (check (and (string? command) (<= (ec.data.bytes/size command) 2400)) "Invalid or long command")
  (authorize! ctx "guest.shell" command)
  (when-not @machine (reset! machine (launch! ctx)))
  (ec.data.codec.json/encode
    (c/api {:op "exec" :id @machine
            :cmd (str "cd /work/review || exit 1\n"
                      (when (some #{"dejavu_fonts"} packages) "export FONTCONFIG_FILE=/tmp/review-fonts.conf\n")
                      command)})))

(defn schema [fields]
  {:type "object" :properties fields :required (vec (keys fields)) :additionalProperties false})

(defn tools [allow]
  (check (and (every? #{"pr.comment" "pr.suggest" "pr.push"} allow)
              (or (not (allow "pr.suggest")) (allow "pr.comment"))) "Invalid review permissions")
  (let [s {:type "string"}
        fields (merge {"report" s "comment" s}
                 (when (allow "pr.push") {"push" {:type "boolean"}})
                 (when (allow "pr.comment") {"publish" {:type "boolean"}})
                 (when (allow "pr.suggest")
                   {"suggestions" {:type "array" :items (schema {"path" s "line" {:type "integer"} "replacement" s})}}))]
    {"shell" {:name "shell" :description "Run shell in the offline ECVM checkout. Use git diff review-base...HEAD."
              :inputSchema (schema {"command" s})}
     "finish" {:name "finish" :description "Save the Org report and Markdown comment. Publish only when enabled."
               :inputSchema (schema fields)}}))

(defn suggestion [s]
  (let [line (get s "line") path (get s "path") replacement (get s "replacement")]
    (check (and (= #{"line" "path" "replacement"} (set (keys s))) (integer? line) (pos? line)
                (string? path) (string? replacement)) "Invalid suggestion")
    {:path path :line line :side "RIGHT" :body (str "```suggestion\n" replacement "\n```")}))

(defn github [args]
  (let [[out rc] (ec.sys/cmd "gh" (into ["api" "--hostname" "github.com"] args))]
    (check (= rc 0) "GitHub request failed")
    (ec.data.codec.json/decode out)))

(defn command! [program args]
  (check (zero? (second (ec.sys/cmd program args))) (str program " failed")))

(defn current! [{:keys [endpoint head base]}]
  (let [p (github [endpoint])]
    (check (and (= "open" (get p "state")) (= head (get-in p ["head" "sha"]))
                (= base (get-in p ["base" "sha"]))) "PR closed or moved")
    p))

(defn send! [ctx action args payload]
  (let [data (ec.data.codec.json/encode payload)]
    (authorize! ctx action data)
    (command! "mkdir" ["review.attempt"])
    (ec.io.fs/write "review.attempt/body.json" data)
    (github (into args ["--input" "review.attempt/body.json"]))))

(defn post! [{:keys [endpoint head] :as ctx} args]
  (let [items (get args "suggestions" [])
        payload (merge {:event "COMMENT" :commit_id head :body (get args "comment")}
                       (when (seq items) {:comments (mapv suggestion items)}))]
    (current! ctx)
    (let [url (get (send! ctx (if (seq items) "pr.suggest" "pr.comment")
                          [(str endpoint "/reviews") "--method" "POST"] payload) "html_url")]
      (check (and (string? url) (not (str/blank? url))) "Missing receipt")
      (ec.io.fs/write "review.sent" url)
      url)))

(defn read-staged! [ctx command expected]
  (let [result (ec.data.codec.json/decode (shell! ctx (str "set -eo pipefail\n" command " | base64")))
        data (get result "output")]
    (check (and (= 0 (get result "exit")) (string? data) (< (count data) 90000)) "Cannot read staged files")
    (ec.io.fs/write "review.b64" data)
    (let [[out rc] (ec.sys/cmd "bash" [(str (ec.sys/env "STELLAR_REVIEW_SRC") "/verify-staged") "review.b64" expected])]
      (ec.io.fs/rm "review.b64")
      (check (= 0 rc) "Invalid path, mode, size or blob hash")
      out)))

(defn changes! [{:keys [head] :as ctx}]
  (let [manifest (read-staged! ctx (str "git diff --cached --raw -z --no-renames --no-abbrev " head " --") "manifest")
        rows (mapv words (str/split-lines manifest))
        paths (mapv second rows)]
    (check (and (seq rows) (= (count rows) (count (set paths)))) "Invalid staged edits")
    {:additions (mapv (fn [[oid path]]
                       (check (re-matches #"[a-f0-9]{40}" oid) "Invalid blob")
                       {:path path :contents (read-staged! ctx (str "git cat-file blob " oid) oid)}) rows)}))

(def mutation "mutation($input: CreateCommitOnBranchInput!) { createCommitOnBranch(input: $input) { commit { oid } } }")
(defn push! [{:keys [vars head machine] :as ctx}]
  (check @machine "Inspect and stage fixes first")
  (let [changes (changes! ctx)
        repo (get vars "repo") branch (get vars "head_ref")
        p (current! ctx)
        default (get-in p ["head" "repo" "default_branch"])]
    (check (and (= repo (get vars "head_repo") (get-in p ["head" "repo" "full_name"]))
                (= repo (get-in p ["base" "repo" "full_name"]))
                (= branch (get-in p ["head" "ref"]))
                (re-matches #"[a-zA-Z0-9_-][a-zA-Z0-9_./-]*" branch)
                (not (str/starts-with? branch "refs/"))
                (not (str/includes? branch ".."))
                (not (str/blank? default)) (not (str/blank? (get vars "base")))
                (= (get vars "base") (get-in p ["base" "ref"]))
                (not (some #(= (str/lower-case branch) (str/lower-case %)) ["main" "master" default (get vars "base")]))
                (= false (get p "draft")) (contains? p "auto_merge") (nil? (get p "auto_merge"))) "Ineligible PR branch")
    (let [info (github [(str "repos/" repo "/branches/" (str/replace branch "/" "%2F"))])]
      (check (and (= branch (get info "name")) (= false (get info "protected"))
                  (= head (get-in info ["commit" "sha"]))) "Protected or changed branch"))
    (let [input {:branch {:repositoryNameWithOwner repo :branchName branch}
                 :expectedHeadOid head :fileChanges changes
                 :message {:headline (str "Apply review fixes for " repo "#" (get vars "number"))}}
          response (send! ctx "pr.push" ["graphql"] {:query mutation :variables {:input input}})
          sha (get-in response ["data" "createCommitOnBranch" "commit" "oid"])]
      (check (and (not (seq (get response "errors"))) (re-matches #"[a-f0-9]{40}" sha) (not= sha head)) "Missing commit receipt")
      (ec.io.fs/write "push.sha" sha)
      (ec.io.fs/write "review.sent" sha)
      sha)))

(defn dispatch! [{:keys [specs machine finished] :as ctx} name args]
  (let [props (get-in specs [name :inputSchema :properties])]
    (check (and props (map? args) (= (set (keys props)) (set (keys args)))) "Unsupported tool or fields")
    (check (and (not @finished) (not (ec.io.fs/exists? "review.attempt"))) "Inactive review")
    (if (= "shell" name)
      (shell! ctx (get args "command"))
      (do
        (check (and (not (and (get args "push") (get args "publish")))
                    (every? #(or (not (contains? args %)) (contains? #{true false} (get args %))) ["push" "publish"])
                    (vector? (get args "suggestions" []))) "Choose one action")
        (authorize! ctx "draft" (ec.data.codec.json/encode args))
        (doseq [[k path] [["comment" "comment.md"] ["report" "report.ec.org"]]]
          (let [text (get args k)]
            (check (and (string? text) (not (str/blank? text))) "Empty review")
            (ec.io.fs/write (str path ".tmp") text)))
        (doseq [path ["comment.md" "report.ec.org"]] (command! "mv" [(str path ".tmp") path]))
        (let [receipt (cond (get args "push") (push! ctx) (get args "publish") (post! ctx args) :else "Saved locally")]
          (reset! finished true)
          (when @machine (c/api {:op "kill" :id @machine}))
          receipt)))))

(defn reply [ctx request]
  (let [params (get request "params")]
    (case (get request "method")
      "initialize" {:result {:protocolVersion "2025-06-18" :capabilities {:tools {}}
                             :serverInfo {:name "review" :version "1"}}}
      "ping" {:result {}}
      "tools/list" {:result {:tools (vec (vals (:specs ctx)))}}
      "tools/call"
      (let [[error text] (try [false (dispatch! ctx (get params "name") (get params "arguments"))]
                              (catch e [true (str e)]))]
        {:result {:isError error :content [{:type "text" :text text}]}})
      {:error {:code -32601 :message "Unsupported method"}})))

(defn main [repo mirror packages allow socket run attempt]
  (let [meta (read-json "run.json") v (get meta "vars")
        ctx (merge (target meta repo)
              {:socket socket :vars v
               :request (merge (select-keys v ["repo" "number" "head_sha" "base_sha" "head_ref" "head_repo" "base"])
                               {"op" "authorize-review" "run" run "attempt" attempt})}
              {:packages (words packages) :specs (tools (set (words allow)))
               :machine (atom nil) :finished (atom false)})]
    (loop []
      (let [line (ec.io/read-line)]
        (when-not (= :eof line)
          (let [req (ec.data.codec.json/decode line)]
            (when (contains? req "id")
              (ec.unix/write 1 (str (ec.data.codec.json/encode (merge {:jsonrpc "2.0" :id (get req "id")} (reply ctx req))) "\n"))))
          (recur))))))
