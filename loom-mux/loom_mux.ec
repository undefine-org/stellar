;; Loomux — Unified Full-Enchant Terminal Multiplexer, Agent Workbench & Live REPL
;;
;; Single-process persistent Enchant Native daemon backed by libghostty-vt.so:
;;   - Work: Native in-process Enchant UI (Triage rail + live stage,
;;     threaded Inbox, frecency-ranked Projects) without a dedicated PTY.
;;     Triage is the only place sessions are seen: a new or focused session is
;;     staged there, never opened as a window of its own (focus-tab!).
;;     g (Alt+g from anywhere) lights a letter on every row; typing it goes
;;     there (work_model.ec jump-hints). + opens a new session in the project
;;     under the cursor (its header shows +).
;;     Pure decisions (rail order, frecency, threads, keys, jump hints) live in
;;     work_model.ec and are tested by test/run-work-model.sh.
;;   - Sessions: Real PTYs backed by libghostty-vt.so with OSC 133/9/777 +
;;     per-harness prompt/state detectors (claude, codex, agy, gemini, opencode).
;;   - Emacs-meets-IntelliJ extensibility platform (~/.config/loom-mux/init.ec):
;;     *commands* (Command Palette Alt+x / Ctrl+g P), *hooks*, *detectors*,
;;     *keymap*, *work-views*, plus live in-mux REPL overlay (Ctrl+g :).
;;   - Session rescue (rescue.ec): panes' agent conversations are recorded so
;;     `Alt+x rescue-sessions` / `loom-mux rescue` reopens what a crash killed.
;;   - Project filter (Alt+p), saved layouts (save/load/list), and
;;     capability-gated JSON-RPC 2.0 MCP server (`loom-mux mcp`).

(ns stellar.core
  (:require [stellar.core.jobs]
            [stellar.core.web-ui :as web-ui]
            [stellar.core.qr :as qr]
            [stellar.core.tailnet-sync :as tailnet-sync]
            [stellar.core.work-model :as wm]
            [stellar.core.settings :as settings]
            [stellar.core.prism :as prism]
            [ui.theme :as theme]
            [stellar.core.motion :as mo]
            [stellar.core.rescue :as rescue]
            [stellar.core.desktop :as desktop]
            [stellar.core.conversation :as conv]
            [stellar.core.codex-watch :as codex-watch]
            [stellar.core.harness :as harness]))

(def *web-port* (atom 7744))
(def *tailnet-ip* (atom nil))

(defn detect-tailnet-ip []
  (if (some? @*tailnet-ip*)
    @*tailnet-ip*
    (let [env-h (env-or "LOOMUX_PUBLIC_HOST" "")
          ip (if (> (count env-h) 0)
               env-h
               (let [out (try (ec.sys/cmd "sh" ["-c" "ip -4 -o addr show tailscale0 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -n1"]) (catch _ nil))
                     s (trim (if (vector? out) (str (first out)) (str (or out ""))))]
                 (if (> (count s) 0) s "127.0.0.1")))]
      (reset! *tailnet-ip* ip)
      ip)))

(defn mobile-origin []
  (str "http://" (detect-tailnet-ip) ":" @*web-port*))

(defn mobile-connect-url []
  (str (mobile-origin) "/connect"))

(def *boot-id* (atom ""))

(defn find-apk-path []
  (let [env-p (env-or "LOOMUX_APK_PATH" "")
        cands (filter #(and (some? %) (> (count %) 0))
                      [env-p
                       (str (ec.sys/cwd) "/loom-mux/Loomux.apk")])]
    (first (filter #(try (ec.io.fs/exists? %) (catch _ false)) cands))))

(defn find-apk-version-path []
  (let [env-p (env-or "LOOMUX_APK_VERSION_PATH" "")
        apk-p (find-apk-path)
        adj-p (when (some? apk-p) (str (parent-dir apk-p) "/apk-version.json"))
        cands (filter #(and (some? %) (> (count %) 0))
                      [env-p
                       adj-p
                       (str (ec.sys/cwd) "/loom-mux/apk-version.json")])]
    (first (filter #(try (ec.io.fs/exists? %) (catch _ false)) cands))))

(defn find-ipa-path []
  (let [cands [(ec.sys/env "LOOMUX_IPA_PATH")
               (str (parent-dir (or (ec.sys/env "LOOMUX_APK_PATH") "")) "/Loomux.ipa")
               (str (ec.sys/cwd) "/loom-mux/Loomux.ipa")]]
    (first (filter #(and (string? %) (> (count %) 0) (ec.io.fs/exists? %)) cands))))

(defn find-wasm-path []
  (let [cands [(ec.sys/env "LOOMUX_WASM_PATH")
               (str (parent-dir (or (ec.sys/env "LOOMUX_APK_PATH") "")) "/enchant_browser.wasm")
               (str (ec.sys/cwd) "/enchant_browser.wasm")
               (str (ec.sys/cwd) "/loom-mux/enchant_browser.wasm")]]
    (first (filter #(and (string? %) (> (count %) 0) (ec.io.fs/exists? %)) cands))))

(defn find-ecimg-path []
  (let [cands [(ec.sys/env "LOOMUX_ECIMG_PATH")
               (str (parent-dir (or (ec.sys/env "LOOMUX_APK_PATH") "")) "/loomux.ecimg")
               (str (ec.sys/cwd) "/loomux.ecimg")
               (str (ec.sys/cwd) "/loom-mux/loomux.ecimg")]]
    (first (filter #(and (string? %) (> (count %) 0) (ec.io.fs/exists? %)) cands))))

(defn pwa-manifest-json []
  (ec.data.codec.json/encode {:name "Loomux" :short_name "Loomux" :start_url "/" :display "standalone"
                   :background_color "#111110" :theme_color "#111110"
                   :icons [{:src "/icon.svg" :sizes "any" :type "image/svg+xml"}]}))

(defn pwa-icon-svg []
  "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 128 128'><rect width='128' height='128' rx='28' fill='#141411'/><text x='64' y='84' font-size='68' text-anchor='middle' fill='#eb5e28' font-family='monospace'>λ</text></svg>")

(defn pwa-sw-js []
  "self.addEventListener('install',()=>self.skipWaiting());self.addEventListener('activate',e=>e.waitUntil(self.clients.claim()));")

(defn read-app-version-json []
  (let [vp (find-apk-version-path)
        parsed (when (some? vp)
                 (try (ec.data.codec.json/decode (ec.io.fs/read vp)) (catch _ nil)))
        apk-p (find-apk-path)]
    (if (map? parsed)
      {:ok true
       :versionCode (parse-int-safe (get parsed "versionCode") 1)
       :versionName (str (or (get parsed "versionName") "1.0.0"))
       :sha256 (str (or (get parsed "sha256") ""))
       :size (parse-int-safe (get parsed "size") 0)
       :builtAt (str (or (get parsed "builtAt") ""))
       :apkUrl "/loomux.apk"
       :bootId @*boot-id*}
      {:ok (some? apk-p)
       :versionCode 1
       :versionName "1.0.0"
       :sha256 ""
       :size 0
       :builtAt ""
       :apkUrl "/loomux.apk"
       :bootId @*boot-id*})))

;; ── Helpers ──────────────────────────────────────────────────────────────────

(defn parse-int-safe [s default-val]
  (if (int? s)
    s
    (if (and (string? s) (> (count s) 0))
      (let [p (try (Integer/parse (trim s) 10) (catch _ nil))]
        (cond
          (int? p) p
          (and (tuple? p) (int? (elem p 0))) (elem p 0)
          :else default-val))
      default-val)))

;; Code sent to `eval` runs inside the daemon. An `in-ns` in it used to leave
;; the daemon in another namespace, where none of its own functions resolve,
;; and the next frame killed it with every pane (2026-12-11). Every eval goes
;; through here and comes back to the namespace it started in.
(defn guarded-eval-string [code]
  (let [ns0 (ec.env/current-ns)]
    (try (ec.sys/eval-string code)
         (finally (when (not= (ec.env/current-ns) ns0) (in-ns (symbol ns0)))))))

(defn env-or [k fallback]
  (let [v (ec.sys/env k)]
    (if (and (string? v) (> (count v) 0)) v fallback)))

(defn home-dir [] (env-or "HOME" "/tmp"))

(defn config-dir []
  (str (home-dir) "/.config/" (env-or "STELLAR_PROFILE" "loom-mux")))

(defn default-session []
  (env-or "LOOM_MUX_SESSION" "loom"))

(defn socket-path-for [session]
  (let [explicit (ec.sys/env "LOOM_MUX_SOCKET")]
    (if (and (string? explicit) (> (count explicit) 0))
      explicit
      (let [xdg (ec.sys/env "XDG_RUNTIME_DIR")
            user (env-or "USER" "user")
            base (if (and (string? xdg) (> (count xdg) 0))
                   (str xdg "/loom-mux")
                   (str "/tmp/loom-mux-" user))]
        (str base "/" session ".sock")))))

(defn parent-dir [path]
  (let [parts (String/split path "/")]
    (if (<= (count parts) 1)
      "."
      (let [prefix (vec (take (- (count parts) 1) parts))
            joined (join "/" prefix)]
        (if (= joined "") "/" joined)))))

(defn path-basename [path]
  (let [parts (filter #(> (count %) 0) (String/split (str path) "/"))]
    (if (empty? parts) (str path) (last parts))))

;; By doubling: a 200-cell pad is ~16 appends, not 200. Every padded row of
;; every frame goes through here, so on a wide terminal this was most of a frame.
(defn repeat-str [s n]
  (cond
    (<= n 0) ""
    (= n 1) s
    :else (let [half (repeat-str s (quot n 2))
                twice (str half half)]
            (if (= (mod n 2) 1) (str twice s) twice))))

(defn pad-or-trunc [s width]
  (let [txt (str (or s ""))
        n (count txt)]
    (cond
      (<= width 0) ""
      (= n width) txt
      (> n width) (if (> width 1) (str (subs txt 0 (- width 1)) "…") (subs txt 0 width))
      :else (str txt (repeat-str " " (- width n))))))

(defn lower-str [s]
  (try (String/downcase (str (or s ""))) (catch _ (str (or s "")))))

(defn contains-ci? [haystack needle]
  (let [n (lower-str needle)]
    (if (= (count n) 0)
      true
      (let [h (lower-str haystack)
            idx (index-of h n)]
        (and (some? idx) (>= idx 0))))))

(defn now-ms []
  (try (ec.lang.time/system-time :millisecond)
       (catch _ (try (ec.lang.time/monotonic-time :millisecond) (catch _ 0)))))

;; Enter reaching a pane, by pty id. A Codex thread that turns active is matched
;; to the pane that just sent Enter (see stellar.core.conversation/correlate).
(def *pane-enter-at* (atom {}))

(defn enter-key? [data]
  (let [d (str data)]
    (or (conv/has? d "\r") (conv/has? d "\n") (conv/has? d "\u001b[13u") (conv/has? d "\u001b[13;"))))

(defn pty-send!
  "Write user input to a pane's pty, noting when it carries Enter."
  [pty-id data]
  (when (enter-key? data)
    (swap! *pane-enter-at* assoc pty-id (now-ms)))
  (ec.pty/write pty-id data))

(defn expand-tilde [path]
  (let [s (trim (str (or path "")))]
    (cond
      (= s "~") (home-dir)
      (starts-with? s "~/") (str (home-dir) (subs s 1 (count s)))
      :else s)))

(defn ansi-fg [rgb]
  (if (and (vector? rgb) (>= (count rgb) 3))
    (str "\u001b[" (theme/rgb->ansi-fg rgb) "m")
    ""))
(defn ansi-bg [rgb]
  (if (and (vector? rgb) (>= (count rgb) 3))
    (str "\u001b[" (theme/rgb->ansi-bg rgb) "m")
    ""))
(def ansi-reset "\u001b[0m")
(def ansi-bold "\u001b[1m")
(def ansi-dim "\u001b[2m")

;; ── Loom Workstation Dark & Light Palettes ───────────────────────────────────

(defn theme-palette [theme]
  (if (= theme "light")
    {:bar-bg      [236 240 245]
     :bar-fg      [78 88 102]
     :surface     [248 250 252]
     :panel-bg    [241 245 249]
     :sel-bg      [219 234 254]
     :sel-fg      [15 23 42]
     :text        [20 26 36]
     :muted       [100 116 139]
     :dim         [130 144 166]
     :brand-bg    [15 118 110]
     :brand-fg    [255 255 255]
     :tab-act-bg  [255 255 255]
     :tab-act-fg  [20 26 36]
     :tab-bg      [226 232 240]
     :tab-fg      [71 85 105]
     :accent      [15 118 110]
     :working     [37 99 235]
     :blocked     [217 119 6]
     :done        [22 163 74]
     :unread      [220 38 38]
     :border      [196 205 218]
     :border-act  [15 118 110]
     :prefix-bg   [217 119 6]
     :prefix-fg   [255 255 255]
     :hint        [192 38 211]}
    {:bar-bg      [25 29 36]
     :bar-fg      [148 163 184]
     :surface     [17 21 28]
     :panel-bg    [22 27 36]
     :sel-bg      [38 50 70]
     :sel-fg      [241 245 249]
     :text        [226 232 240]
     :muted       [130 144 166]
     :dim         [110 124 146]
     :brand-bg    [20 184 166]
     :brand-fg    [15 23 42]
     :tab-act-bg  [48 60 80]
     :tab-act-fg  [248 250 252]
     :tab-bg      [31 36 46]
     :tab-fg      [148 163 184]
     :accent      [79 209 197]
     :working     [99 179 237]
     :blocked     [246 173 85]
     :done        [104 211 145]
     :unread      [252 129 129]
     :border      [55 65 81]
     :border-act  [79 209 197]
     :prefix-bg   [245 158 11]
     :prefix-fg   [15 23 42]
     :hint        [232 121 249]}))

;; ── Global Live Daemon State & Emacs/IntelliJ Extensibility Registries ───────

(def *state* (atom nil))
(def *commands* (atom {}))
(def *hooks* (atom {}))
(def *detectors* (atom {}))
(def *keymap* (atom {}))
(def *work-views* (atom {}))
(def *work-cards* (atom {}))
(def *watchdogs* (atom {}))
(def *init-status* (atom {:path nil :loaded? false :error nil :loaded-at 0}))
(def *copilot-yolo* (atom false))
(def *providers* (atom {}))

(defn configure! [opts]
  (when-let [order (:triage opts)] (set-triage-order! order))
  (when-let [model (:model opts)] (reset! harness/*model* model))
  (swap! *providers* merge (dissoc opts :triage :model)))

(defn- inbox-path [] (str (config-dir) "/inbox.jsonl"))

(defn- local-inbox []
  (let [p (inbox-path)
        lines (if (ec.io.fs/file? p) (String/split (ec.io.fs/read p) "\n") [])]
    {"viewer" (current-user-name)
     "messages" (vec (keep #(when (> (count %) 0) (ec.data.codec.json/decode %)) lines))}))

(defn- inbox-call [op arg]
  (if-let [f (get-in @*providers* [:inbox op])]
    (f arg)
    (case op
      :list (local-inbox)
      :send (if (and (seq (:to arg)) (not= (:to arg) (current-user-name)))
              {:ok false :error "Local inbox only. Configure a delivery provider."}
              (do (ec.io.fs/mkdir-p (config-dir))
                  (ec.io.fs/append (inbox-path) (str (ec.data.codec.json/encode (:message arg)) "\n"))
                  {:ok true}))
      {:ok false :error "No provider configured"})))
(def *copilot-last-cells* (atom []))
(def *last-watchdog-ms* (atom 0))
(def *prompts* (atom {}))
(def *custom-projects* (atom {}))
(def *triage-buckets* (atom {}))
(def *archived-inbox* (atom {}))
(def *read-threads* (atom {}))
(def *thread-assign* (atom {}))   ;; thread-id -> {"project" "path" "brief" "prompt" "by"}
(def *project-visits* (atom {}))  ;; project path -> [visit-ms ...] (frecency)
(def *activity-visits* (atom {})) ;; project path -> [session-ms ...] from agent session logs
(def *triage-mode* (atom :project)) ;; :project | :status | :parked
(def *triage-order* (atom {}))      ;; {:projects ORDER :sessions ORDER}, set from init.ec; {} = default
(def *claimed-threads* (atom {}))
(def *snoozed-threads* (atom {}))  ;; thread-id -> until-ms
(def *proposal-tries* (atom #{}))  ;; thread ids the copilot was asked about this run
(def *tailnet-tx* (atom 0))
(def *tailnet-last-snap* (atom nil))
(def *tailnet-tx-log* (atom []))
(def *tailnet-streams* (atom {}))
(def *last-tailnet-sync-ms* (atom 0))
(def *tm-links* (atom {}))

(def *snapshots* (atom {}))
(def *snap-tx* (atom 0))
(def *peers* (atom []))
(def *grants* (atom {}))
(def *grant-scope* (atom nil))

(defn current-user-name []
  (env-or "USER" "local"))

(defn grants-state-path []
  (str (config-dir) "/grants.json"))

(defn peers-state-path []
  (str (config-dir) "/peers.json"))

(defn query-param [query key]
  (if (or (nil? query) (= (count query) 0))
    nil
    (let [parts (String/split query "&")
          prefix (str key "=")]
      (first (keep #(when (starts-with? % prefix) (subs % (count prefix) (count %))) parts)))))

(defn save-grants-state! []
  (try
    (let [fp (grants-state-path)]
      (ec.io.fs/mkdir-p (parent-dir fp))
      (ec.io.fs/write fp (ec.data.codec.json/encode @*grants*))
      (try (ec.runtime.process/run "chmod" ["600" fp]) (catch _ nil))
      true)
    (catch _ false)))

(defn load-grants-state! []
  (try
    (let [fp (grants-state-path)]
      (when (ec.io.fs/exists? fp)
        (let [d (ec.data.codec.json/decode (ec.io.fs/read fp))]
          (when (map? d)
            (reset! *grants*
                    (reduce-kv
                      (fn [acc k v]
                        (if (map? v)
                          (assoc acc (str k)
                                 {:grantee (str (or (get v "grantee") k))
                                  :token (str (or (get v "token") ""))
                                  :caps (vec (map str (or (get v "caps") ["read"])))
                                  :scope (str (or (get v "scope") ""))
                                  :preset (str (or (get v "preset") "custom"))
                                  :created_at (or (get v "created_at") 0)})
                          acc))
                      {}
                      d))))))
    (catch _ nil)))

(defn save-peers-state! []
  (try
    (let [fp (peers-state-path)]
      (ec.io.fs/mkdir-p (parent-dir fp))
      (ec.io.fs/write fp (ec.data.codec.json/encode @*peers*))
      (try (ec.runtime.process/run "chmod" ["600" fp]) (catch _ nil))
      true)
    (catch _ false)))

(defn load-peers-state! []
  (try
    (let [fp (peers-state-path)]
      (when (ec.io.fs/exists? fp)
        (let [d (ec.data.codec.json/decode (ec.io.fs/read fp))]
          (when (vector? d)
            (reset! *peers*
                    (vec (keep (fn [v]
                                 (when (map? v)
                                   {:name (str (or (get v "name") ""))
                                    :host (str (or (get v "host") "127.0.0.1"))
                                    :port (parse-int-safe (get v "port") 7744)
                                    :token (str (or (get v "token") ""))
                                    :scope (str (or (get v "scope") ""))
                                    :caps (vec (map str (or (get v "caps") [])))}))
                               d)))))))
    (catch _ nil)))

(defn mint-grant-token []
  (let [r (try (ec.runtime.process/run "/bin/sh" ["-c" "head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \\n'"])
               (catch _ nil))
        hex (when (and (map? r) (= (:exit r) 0)) (trim (str (or (:out r) ""))))]
    (if (and (string? hex) (>= (count hex) 16))
      (str "lmx_" hex)
      (str "lmx_" (now-ms) "_" (ec.io.crypto/term-hash (str (now-ms) (current-user-name) (count @*grants*)))))))

(defn user-uid-map []
  (try
    (let [raw (ec.io.fs/read "/etc/passwd")
          lines (String/split raw "\n")]
      (reduce (fn [acc line]
                (let [parts (String/split line ":")]
                  (if (>= (count parts) 3)
                    (assoc acc (nth parts 0) (parse-int-safe (nth parts 2) -1))
                    acc)))
              {}
              lines))
    (catch _ {})))

(defn discover-workstation-users []
  (if-let [f (:people @*providers*)] (f) []))

(defn preset-caps [preset]
  (cond
    (= preset "view") ["read"]
    (= preset "pair") ["read" "write" "attach"]
    (= preset "full") ["read" "write" "attach" "eval"]
    :else ["read" "write" "attach" "eval"]))

(defn encode-peer-uri [grant]
  (let [me (current-user-name)
        host (or (detect-tailnet-ip) "127.0.0.1")
        port (or @*web-port* 7744)
        caps-s (join "," (or (:caps grant) ["read"]))
        scope-s (str (or (:scope grant) ""))]
    (str "loomux://peer?name=" me
         "&host=" host
         "&port=" port
         "&token=" (:token grant)
         "&caps=" caps-s
         (when (> (count scope-s) 0) (str "&scope=" scope-s)))))

(defn parse-peer-uri [uri]
  (let [s (trim (str (or uri "")))
        q-idx (index-of s "?")]
    (when (and (starts-with? s "loomux://peer") (some? q-idx) (>= q-idx 0))
      (let [q (subs s (+ q-idx 1) (count s))
            nm (query-param q "name")
            host (or (query-param q "host") "127.0.0.1")
            port (parse-int-safe (query-param q "port") 7744)
            tok (or (query-param q "token") "")
            scope (or (query-param q "scope") "")
            caps-raw (or (query-param q "caps") "")
            caps (if (> (count caps-raw) 0) (vec (filter #(> (count %) 0) (String/split caps-raw ","))) [])]
        (when (and nm (> (count nm) 0) (> (count tok) 0))
          {:name nm :host host :port port :token tok :scope scope :caps caps})))))

(defn grant-peer!
  ([grantee] (grant-peer! grantee {}))
  ([grantee opts]
   (let [g-name (trim (str (or grantee "")))
         preset (str (or (:preset opts) (get opts "preset") "full"))
         raw-caps (or (:caps opts) (get opts "caps"))
         caps (cond
                (vector? raw-caps) (vec (filter #(> (count %) 0) (map str raw-caps)))
                (and (string? raw-caps) (> (count raw-caps) 0))
                (vec (filter #(> (count %) 0) (map trim (String/split raw-caps ","))))
                :else (preset-caps preset))
         scope (trim (str (or (:scope opts) (get opts "scope") "")))
         existing (get @*grants* g-name)
         tok (if (and (map? existing) (> (count (str (or (:token existing) ""))) 8) (not (:rotate opts)))
               (:token existing)
               (mint-grant-token))
         rec {:grantee g-name
              :token tok
              :caps caps
              :scope scope
              :preset preset
              :created_at (now-ms)}]
     (if (= (count g-name) 0)
       {:ok false :error "grantee username required"}
       (do
         (reset! *grants* (assoc @*grants* g-name rec))
         (save-grants-state!)
         {:ok true :grant rec :connect_uri (encode-peer-uri rec)})))))

(defn revoke-peer! [grantee]
  (let [g-name (trim (str (or grantee "")))]
    (reset! *grants* (dissoc @*grants* g-name))
    (save-grants-state!)
    {:ok true :revoked g-name}))

(defn grants []
  (vec (map (fn [[_ g]] (assoc g :connect_uri (encode-peer-uri g))) @*grants*)))

(defn peers []
  (vec (map (fn [p] (assoc p :has_token (> (count (str (or (:token p) ""))) 0) :token "***")) @*peers*)))

(defn find-peer [peer-ref]
  (let [nm (if (keyword? peer-ref) (name peer-ref) (str (or peer-ref "")))]
    (first (filter #(= (:name %) nm) @*peers*))))

(defn share-grant-via-inbox! [grantee]
  (let [g-name (trim (str (or grantee "")))
        g (get @*grants* g-name)]
    (if (nil? g)
      {:ok false :error (str "no active grant for " g-name)}
      (let [uri (encode-peer-uri g)
            me (current-user-name)
            scope-lbl (if (> (count (:scope g)) 0) (str " (scope: " (:scope g) ")") " (all sessions)")
            body (str "Loomux session share from @" me scope-lbl "\n"
                      "Capabilities: " (join ", " (:caps g)) "\n\n"
                      "Accept in Loomux TUI (Alt+s) or Mobile (Peers), or run:\n"
                      "  loom-mux connect '" uri "'\n\n"
                      uri)
            res (try (inbox-call :share {:to g-name :title (str "Stellar share from @" me scope-lbl) :text body})
                     (catch e {:ok false :error (str e)}))]
        (assoc res :connect_uri uri)))))

(defn extract-uri-from-text [s]
  (let [txt (str (or s ""))
        idx (index-of txt "loomux://peer?")]
    (when (and (some? idx) (>= idx 0))
      (let [tail (subs txt idx (count txt))
            end (loop [i 0]
                  (if (>= i (count tail))
                    i
                    (let [ch (subs tail i (+ i 1))]
                      (if (or (= ch " ") (= ch "\n") (= ch "\r") (= ch "\t") (= ch "'") (= ch "\""))
                        i
                        (recur (+ i 1))))))]
        (subs tail 0 end)))))

(defn extract-inbox-invites [messages]
  (vec (keep (fn [m]
               (let [topic (str (or (get m "topic") (:topic m) ""))
                     title (str (or (get m "title") (:title m) ""))
                     body (str (or (get m "body") (:body m) (get m "preview") (:preview m) ""))
                     uri (or (extract-uri-from-text body) (extract-uri-from-text title))
                     parsed (when uri (parse-peer-uri uri))]
                 (when parsed
                   (assoc parsed
                          :uri uri
                          :from (str (or (get m "from") (:from m) (get m "sender") (:sender m) (:name parsed)))
                          :msg_id (str (or (get m "id") (:id m) ""))
                          :topic topic
                          :connected (some? (find-peer (:name parsed)))))))
             (or messages []))))

(def *pending-actions* (atom {}))
(def *dismissed-actions* (atom #{}))
(def *classified-msg-ids* (atom #{}))

(defn infer-scope-from-text [text known-names]
  (let [t (str (or text ""))
        matched (first (filter #(and (string? %) (>= (count %) 2) (contains-ci? t %)) known-names))]
    (if matched
      matched
      (let [toks (String/split t " ")]
        (or (first (keep (fn [raw-tok]
                           (let [clean (trim (join "" (filter #(not (or (= % ",") (= % ".") (= % "?") (= % "!") (= % "'") (= % "\"") (= % "(") (= % ")") (= % ":")))
                                                              (map str (seq raw-tok)))))]
                             (when (and (>= (count clean) 3) (some? (index-of clean "-")) (not (starts-with? clean "--")) (not (starts-with? clean "http")))
                               clean)))
                         toks))
            "")))))

(defn detect-fast-inbox-action [m known-names]
  (let [me (current-user-name)
        mid (str (or (get m "id") (:id m) (get m "thread") (:thread m) ""))
        sender (str (or (get m "sender") (:sender m) (get m "from") (:from m) ""))
        topic (str (or (get m "topic") (:topic m) ""))
        title (str (or (get m "title") (:title m) ""))
        body (str (or (get m "body") (:body m) (get m "preview") (:preview m) ""))
        full (str title " " body)
        uri (or (extract-uri-from-text body) (extract-uri-from-text title))]
    (cond
      (= (count mid) 0) nil
      (= sender me) nil
      (some? uri)
      (let [parsed (parse-peer-uri uri)]
        (when (and parsed (nil? (find-peer (:name parsed))))
          {:id (str "invite:" mid)
           :kind "peer-invite"
           :msg_id mid
           :from (if (> (count sender) 0) sender (:name parsed))
           :title (str "Connect to @" (:name parsed) (when (> (count (:scope parsed)) 0) (str " (" (:scope parsed) ")")))
           :summary (str "@" (:name parsed) " shared their Loomux session"
                         (when (> (count (:scope parsed)) 0) (str " · scope: " (:scope parsed)))
                         " [" (join "," (:caps parsed)) "]")
           :uri uri
           :peer_name (:name parsed)
           :scope (:scope parsed)
           :caps (:caps parsed)
           :approve_label "Accept & Connect"
           :decline_label "Dismiss"
           :source "fast"
           :created_at (or (get m "created") (now-ms))}))

      (or (= topic "loom/grant-request")
          (and (or (contains-ci? full "share") (contains-ci? full "grant") (contains-ci? full "connect") (contains-ci? full "access") (contains-ci? full "hop into"))
               (or (contains-ci? full "session") (contains-ci? full "loom") (contains-ci? full "repl") (contains-ci? full "workspace") (contains-ci? full "folder") (contains-ci? full "tasks"))))
      (let [grantee (if (> (count sender) 0) sender "teammate")
            preset (cond
                     (or (contains-ci? full "read-only") (contains-ci? full "view only") (contains-ci? full "watch")) "view"
                     (or (contains-ci? full "no repl") (contains-ci? full "pair only")) "pair"
                     :else "full")
            scope (infer-scope-from-text full known-names)
            preset-lbl (cond (= preset "view") "View (read)" (= preset "pair") "Pair (read+write)" :else "Full + REPL")]
        {:id (str "grant-req:" mid)
         :kind "grant-request"
         :msg_id mid
         :from grantee
         :grantee grantee
         :preset preset
         :scope scope
         :title (str "Share " (if (> (count scope) 0) scope "sessions") " with @" grantee)
         :summary (str "@" grantee " requested " preset-lbl (when (> (count scope) 0) (str " on " scope))
                       " — \"" (pad-or-trunc (trim (if (> (count title) 0) title body)) 64) "\"")
         :raw_text (pad-or-trunc (trim full) 240)
         :approve_label "Approve & Share"
         :decline_label "Decline"
         :source "fast"
         :created_at (or (get m "created") (now-ms))})

      :else nil)))

(defn pending-notifications []
  (vec (sort-by #(- 0 (or (:created_at %) 0))
                (filter #(not (contains? @*dismissed-actions* (:id %)))
                        (vals @*pending-actions*)))))

(defn ingest-inbox-actions! [messages]
  (let [st @*state*
        tab-names (map :name (filter #(not= (:kind %) :work) (or (:tabs st) [])))
        proj-names (map :name (or (get-in st [:work :projects]) []))
        known (vec (distinct (filter #(and (string? %) (> (count %) 1)) (concat tab-names proj-names))))
        proj-hint (join ", " (take 20 known))
        me (current-user-name)]
    (doseq [m (take 25 (or messages []))]
      (let [mid (str (or (get m "id") (:id m) (get m "thread") (:thread m) ""))
            sender (str (or (get m "sender") (:sender m) (get m "from") (:from m) ""))
            fast (detect-fast-inbox-action m known)]
        (cond
          (some? fast)
          (when (not (contains? @*dismissed-actions* (:id fast)))
            (swap! *pending-actions* assoc (:id fast) fast)
            (swap! *classified-msg-ids* conj mid))

          (and (> (count mid) 0)
               (> (count sender) 0)
               (not= sender me)
               (not (contains? @*classified-msg-ids* mid)))
          (do
            (swap! *classified-msg-ids* conj mid)
            (try
              (harness/classify-inbox-action-async!
                {:from sender
                 :topic (str (or (get m "topic") (:topic m) ""))
                 :title (str (or (get m "title") (:title m) ""))
                 :body (str (or (get m "body") (:body m) (get m "preview") (:preview m) ""))
                 :projects-hint proj-hint}
                (fn [res]
                  (when (and (:ok res) (= (get (:ok res) "kind") "grant-request"))
                    (let [d (:ok res)
                          nid (str "grant-req:" mid)
                          grantee (let [g (trim (str (or (get d "grantee") sender)))] (if (> (count g) 0) g sender))
                          preset (let [p (trim (str (or (get d "preset") "full")))] (if (or (= p "view") (= p "pair") (= p "full")) p "full"))
                          scope (trim (str (or (get d "scope") "")))
                          card {:id nid
                                :kind "grant-request"
                                :msg_id mid
                                :from sender
                                :grantee grantee
                                :preset preset
                                :scope scope
                                :title (let [t (trim (str (or (get d "title") "")))]
                                         (if (> (count t) 0) t (str "Share " (if (> (count scope) 0) scope "sessions") " with @" grantee)))
                                :summary (trim (str (or (get d "summary") (str "@" grantee " requested session access"))))
                                :raw_text (pad-or-trunc (trim (str (or (get m "title") "") " " (or (get m "body") ""))) 240)
                                :approve_label "Approve & Share"
                                :decline_label "Decline"
                                :source "harness"
                                :created_at (or (get m "created") (now-ms))}]
                      (when (not (contains? @*dismissed-actions* nid))
                        (swap! *pending-actions* assoc nid card)
                        (try (compose-and-send-frame! true) (catch _ nil)))))))
              (catch _ nil))))))
    (count (pending-notifications))))

(defn cycle-notification-preset! [nid]
  (when-let [n (get @*pending-actions* nid)]
    (when (= (:kind n) "grant-request")
      (let [cur (or (:preset n) "full")
            nxt (cond (= cur "view") "pair" (= cur "pair") "full" :else "view")]
        (swap! *pending-actions* assoc-in [nid :preset] nxt)
        nxt))))

(defn dismiss-notification! [nid]
  (swap! *dismissed-actions* conj nid)
  (swap! *pending-actions* dissoc nid)
  {:ok true :dismissed nid})

(defn approve-notification!
  ([nid] (approve-notification! nid {}))
  ([nid overrides]
   (let [n (get @*pending-actions* nid)]
     (if (nil? n)
       {:ok false :error (str "notification not found: " nid)}
       (cond
         (= (:kind n) "grant-request")
         (let [grantee (str (or (:grantee overrides) (get overrides "grantee") (:grantee n) (:from n)))
               preset (str (or (:preset overrides) (get overrides "preset") (:preset n) "full"))
               scope (str (or (when (contains? overrides :scope) (:scope overrides))
                              (when (contains? overrides "scope") (get overrides "scope"))
                              (:scope n) ""))
               gr (grant-peer! grantee {:preset preset :scope scope})
               inbox-res (when (:ok gr) (share-grant-via-inbox! grantee))]
           (when (:ok gr)
             (swap! *dismissed-actions* conj nid)
             (swap! *pending-actions* dissoc nid)
             (when (> (count (str (or (:msg_id n) ""))) 0)
               (try (archive-inbox-msg! (:msg_id n) false) (catch _ nil))))
           (assoc gr :approved nid :inbox inbox-res))

         (= (:kind n) "peer-invite")
         (let [r (connect-peer-uri! (:uri n))]
           (when (:ok r)
             (swap! *dismissed-actions* conj nid)
             (swap! *pending-actions* dissoc nid))
           (assoc r :approved nid))

         :else
         {:ok false :error (str "unsupported notification kind: " (:kind n))})))))

(defn http-header [raw-req hdr-name]
  (let [sep (index-of raw-req "\r\n\r\n")
        hdrs (if (and (some? sep) (>= sep 0)) (subs raw-req 0 sep) raw-req)
        lines (String/split hdrs "\r\n")
        prefix (str (lower-str hdr-name) ":")]
    (first (keep (fn [l]
                   (when (starts-with? (lower-str l) prefix)
                     (trim (subs l (count prefix) (count l)))))
                 lines))))

(defn find-grant-by-token [tok]
  (when (and (string? tok) (> (count tok) 0))
    (first (keep (fn [[_ g]] (when (= (:token g) tok) g)) @*grants*))))

;; ── Who is calling over HTTP ─────────────────────────────────────────────────
;; The web port listens on the tailnet, which every station user (and every
;; local account, through the station's own address) can reach. A request is
;; the owner only when its tailnet login maps to this daemon's Unix user and
;; it does not come from the station itself. Anyone else needs a grant token.

(def *http-peer* (atom nil))
(def *whois* (atom {}))

(defn- daemon-user []
  (or (ec.sys/env "USER") (trim (str (first (ec.sys/cmd "id" ["-un"]))))))

(defn- login-users []
  (if-let [f (:logins @*providers*)] (f) {}))

(defn- tailnet-login [ip]
  (let [hit (get @*whois* ip)]
    (if (and hit (< (- (now-ms) (:at hit)) 300000))
      (:login hit)
      (let [login (try (let [[out code] (ec.sys/cmd "tailscale" ["whois" "--json" ip])]
                         (when (= code 0) (get-in (ec.data.codec.json/decode out) ["UserProfile" "LoginName"])))
                       (catch _ nil))]
        (swap! *whois* assoc ip {:login login :at (now-ms)})
        login))))

(def *own-ips* (atom nil))

(defn- own-ips
  "This station's own addresses: every local account can connect from them."
  []
  (when (nil? @*own-ips*)
    (reset! *own-ips*
      (set (concat ["127.0.0.1" (env-or "LOOM_MUX_WEB_HOST" "127.0.0.1")]
                   (try (let [[out code] (ec.sys/cmd "tailscale" ["ip"])]
                          (if (= code 0) (filter #(> (count %) 0) (map trim (String/split out "\n"))) []))
                        (catch _ []))))))
  @*own-ips*)

(defn owner-peer? [ip]
  (if (and (= ip "127.0.0.1") (= (ec.sys/env "LOOM_MUX_OWNER_LOOPBACK") "1"))
    ;; Test harnesses only: production listens on the tailnet address.
    true
  (and (string? ip)
       (not (contains? (own-ips) ip))
       (let [login (tailnet-login ip)]
         (and (string? login) (= (get (login-users) login) (daemon-user)))))))

(defn authorize-http-request [raw-req required-cap]
  (let [x-tok (http-header raw-req "x-loom-token")
        auth-hdr (http-header raw-req "authorization")
        bearer (when (and (string? auth-hdr) (starts-with? (lower-str auth-hdr) "bearer "))
                 (trim (subs auth-hdr 7 (count auth-hdr))))
        tok (or x-tok bearer)
        peer-hdr (http-header raw-req "x-loom-peer")
        strict? (= (ec.sys/env "LOOM_MUX_REQUIRE_TOKEN") "1")
        is-peer-call? (or (some? peer-hdr) (some? tok) strict?)]
    (if (not is-peer-call?)
      (if (owner-peer? @*http-peer*)
        {:ok true :grant nil :caller "owner"}
        {:ok false :status "403 Forbidden" :error "not your tailnet device: use a grant token"})
      (let [g (find-grant-by-token tok)]
        (cond
          (nil? g)
          {:ok false :status "403 Forbidden" :error "grant denied or revoked"}
          (and (some? required-cap) (not (some #(= % required-cap) (:caps g))))
          {:ok false :status "403 Forbidden" :error (str "capability '" required-cap "' not granted to @" (:grantee g))}
          :else
          {:ok true :grant g :caller (:grantee g)})))))

(defn tab-matches-scope? [tab-or-item scope]
  (let [sc (trim (str (or scope "")))]
    (if (= (count sc) 0)
      true
      (let [hay (str (or (:name tab-or-item) (:tab_name tab-or-item) "") " "
                     (or (:project tab-or-item) "") " "
                     (or (:cwd tab-or-item) ""))]
        (contains-ci? hay sc)))))

(defn capture-snapshot! [pane reason]
  (when (and pane (:vt-id pane))
    (let [tx (+ @*snap-tx* 1)
          plain (ec.vt/format (:vt-id pane) "plain" true)
          html (ec.vt/format (:vt-id pane) "html" false)
          entry {:tx tx :ts (now-ms) :reason (str reason) :plain plain :html html}
          pid (:id pane)
          prev (or (get @*snapshots* pid) [])
          capped (if (>= (count prev) 20) (conj (vec (rest prev)) entry) (conj prev entry))]
      (reset! *snap-tx* tx)
      (reset! *snapshots* (assoc @*snapshots* pid capped))
      entry)))

(defn snapshots [pane-or-ref]
  (let [pid (if (map? pane-or-ref) (:id pane-or-ref) (str pane-or-ref))]
    (or (get @*snapshots* pid) [])))

(defn as-of [pane-or-ref tx]
  (first (filter #(= (:tx %) tx) (snapshots pane-or-ref))))

;; ── Multi-Host Mesh HTTP Client (Zero-Crate over ec.tcp/*) ───────────────────

(defn http-peer-req
  ([host port method path body-str] (http-peer-req host port method path body-str nil))
  ([host port method path body-str token]
   (try
     (let [fd (ec.tcp/connect host port)
           auth-hdrs (if (and (string? token) (> (count token) 0))
                       (str "\r\nX-Loom-Peer: " (current-user-name) "\r\nX-Loom-Token: " token)
                       "")
           req (if (= method "POST")
                 (str "POST " path " HTTP/1.1\r\nHost: " host ":" port auth-hdrs "\r\nContent-Type: application/json\r\nContent-Length: " (ec.str/byte-size body-str) "\r\nConnection: close\r\n\r\n" body-str)
                 (str "GET " path " HTTP/1.1\r\nHost: " host ":" port auth-hdrs "\r\nConnection: close\r\n\r\n"))]
       (ec.unix/write fd req)
       (let [raw (loop [acc "" tries 0]
                   (if (>= tries 80)
                     acc
                     (let [ev (ec.pty/poll [] [fd] 25)]
                       (if (> (count (:fds ev)) 0)
                         (let [ch (ec.unix/read fd 65536)]
                           (cond
                             (= ch :eof) acc
                             (some? ch) (recur (str acc ch) (+ tries 1))
                             :else (recur acc (+ tries 1))))
                         (recur acc (+ tries 1))))))]
         (ec.unix/close fd)
         (let [sep (index-of raw "\r\n\r\n")]
           (if (and (some? sep) (>= sep 0))
             (try (ec.data.codec.json/decode (subs raw (+ sep 4) (count raw))) (catch _ nil))
             nil))))
     (catch _ nil))))

(defn peer-req [peer method path body-str]
  (http-peer-req (:host peer) (:port peer) method path body-str (:token peer)))

(defn add-mesh-peer!
  ([name host port] (add-mesh-peer! name host port "" "" []))
  ([name host port token] (add-mesh-peer! name host port token "" []))
  ([name host port token scope caps]
   (let [p {:name (str name)
            :host (str host)
            :port (parse-int-safe port 7744)
            :token (str (or token ""))
            :scope (str (or scope ""))
            :caps (vec (map str (or caps [])))}
         cur (vec (filter #(not= (:name %) (:name p)) @*peers*))]
     (reset! *peers* (conj cur p))
     (save-peers-state!)
     p)))

(defn remove-mesh-peer! [peer-name]
  (let [nm (if (keyword? peer-name) (name peer-name) (str (or peer-name "")))]
    (reset! *peers* (vec (filter #(not= (:name %) nm) @*peers*)))
    (save-peers-state!)
    {:ok true :removed nm}))

(defn connect-peer-uri! [uri]
  (let [parsed (parse-peer-uri uri)]
    (if (nil? parsed)
      {:ok false :error "invalid loomux://peer?... URI"}
      (let [p (add-mesh-peer! (:name parsed) (:host parsed) (:port parsed) (:token parsed) (:scope parsed) (:caps parsed))]
        {:ok true :peer (assoc p :token "***" :has_token true)}))))

(defn mesh-eval [peer-ref code-or-form]
  (let [code (if (string? code-or-form) code-or-form (pr-str code-or-form))
        nm (if (keyword? peer-ref) (name peer-ref) (str (or peer-ref "")))]
    (if (or (= nm "local") (= nm ""))
      (try {:ok true :host "local" :value (str (guarded-eval-string code))}
           (catch e {:ok false :host "local" :error (str e)}))
      (let [peer (find-peer nm)]
        (if (nil? peer)
          {:ok false :host nm :error (str "peer not connected: " nm)}
          (let [r (peer-req peer "POST" "/api/action" (ec.data.codec.json/encode {:op "eval" :host "local" :code code}))]
            (if (map? r)
              (assoc r :host nm)
              {:ok false :host nm :error "peer unreachable"})))))))

(defn on
  "Evaluate an Enchant form or code string inside a connected peer's live Loomux REPL.
   Example: (on :ahmed '(count (*tabs*)))"
  [peer-ref code-or-form]
  (mesh-eval peer-ref code-or-form))

(defn mesh-map
  "Fan out an Enchant expression across local + all connected peer REPLs."
  [code-or-form]
  (let [code (if (string? code-or-form) code-or-form (pr-str code-or-form))
        local-res (mesh-eval "local" code)]
    (reduce (fn [acc peer]
              (assoc acc (:name peer) (mesh-eval (:name peer) code)))
            {"local" local-res}
            @*peers*)))

(defn mesh-read-pane [peer-ref target fmt unwrap?]
  (let [peer (find-peer peer-ref)]
    (if (nil? peer)
      {:ok false :error (str "peer not connected: " peer-ref)}
      (let [qs (str "/api/pane?id=" (str (or target "")) "&host=local&format=" (or fmt "plain")
                    (when unwrap? "&mode=full"))
            r (peer-req peer "GET" qs "")]
        (or r {:ok false :error "peer unreachable"})))))

(defn mesh-send-keys [peer-ref target text enter?]
  (let [peer (find-peer peer-ref)]
    (if (nil? peer)
      {:ok false :error (str "peer not connected: " peer-ref)}
      (let [r (peer-req peer "POST" "/api/action"
                        (ec.data.codec.json/encode {:op "send-keys" :host "local" :target target :text text :enter enter?}))]
        (or r {:ok false :error "peer unreachable"})))))

(defn mesh-grep-all [pattern]
  (let [local-hits (vec (map #(assoc % :host "local") (grep-panes pattern)))
        remote-hits (reduce
                      (fn [acc peer]
                        (let [r (peer-req peer "POST" "/api/action"
                                          (ec.data.codec.json/encode {:op "local-grep" :pattern pattern}))
                              ms (when (map? r) (or (get r "matches") []))]
                          (into acc (map #(assoc % "host" (:name peer)) ms))))
                      []
                      @*peers*)]
    (into local-hits remote-hits)))


(defn set-status-msg!
  "Set transient status message in the bottom status bar."
  [msg]
  (reset! *state* (assoc @*state* :status-msg msg))
  msg)

(defn invoke-command-fn!
  "Invoke a registered command fn (supports 0-arity and legacy 1-arity (fn [st] ...))."
  [f]
  (try
    (f)
    (catch e
      (if (contains-ci? (str e) "no matching clause for fn/0")
        (f @*state*)
        (set-status-msg! (str "ERR: " e))))))

(defn def-command!
  "Register a named command in the Command Palette (Emacs M-x / IntelliJ Ctrl+Shift+A)."
  [id spec]
  (let [m @*commands*]
    (reset! *commands* (assoc m id (assoc spec :id id))))
  id)

(defn def-hook!
  "Attach a lifecycle hook (:on-tab-create, :on-tab-close, :on-pane-output,
   :on-pane-state-change, :on-osc-event, :on-client-attach, :on-client-detach)."
  [event-kw hook-id f]
  (let [hm @*hooks*
        cur (or (get hm event-kw) {})]
    (reset! *hooks* (assoc hm event-kw (assoc cur hook-id f))))
  hook-id)

(defn emit-hook! [event-kw payload]
  (let [hooks (get @*hooks* event-kw)]
    (when (map? hooks)
      (doseq [[_ f] hooks]
        (try (f payload) (catch _ nil))))))

(defn def-detector!
  "Register a per-harness or global prompt/state detector fn: (fn [pane plain-text] -> nil | \"blocked\" | \"done\" | \"working\")."
  [id f]
  (reset! *detectors* (assoc @*detectors* id f))
  id)

(defn bind-key!
  "Bind a key sequence or prefix key to a registered command id."
  [key-seq cmd-id]
  (reset! *keymap* (assoc @*keymap* key-seq cmd-id))
  key-seq)

(defn def-work-view!
  "Register a custom sub-view inside the native Work tab."
  [id spec]
  (reset! *work-views* (assoc @*work-views* id (assoc spec :id id)))
  id)

(defn def-work-card!
  "Register a custom status/widget card rendered in both the TUI Work tab and Mobile Sessions view.
   `spec` is {:title \"My Card\" :render (fn [st] \"line 1\nline 2\")}."
  [id spec]
  (reset! *work-cards* (assoc @*work-cards* id (assoc spec :id id)))
  id)

(defn def-watchdog!
  "Register a proactive watchdog rule checked periodically (~5s) on every non-work pane.
   `spec` is {:doc \"...\" :when (fn [tab pane] bool) :action (fn [tab pane] ...)}."
  [id spec]
  (reset! *watchdogs* (assoc @*watchdogs* id (assoc spec :id id)))
  id)

(defn def-project!
  "Register an explicit project in the Loomux Project Roster (for init.ec)."
  [id spec]
  (reset! *custom-projects* (assoc @*custom-projects* id (assoc spec :id id)))
  id)

(defn set-triage-order!
  "Choose how Triage's project view is ordered (for init.ec). `opts` is
   {:projects ORDER :sessions ORDER}; omitted keys keep the default.
   Projects: :created (newest session first, default), :urgency, :name.
   Sessions: :created (newest first, default), :opened, :urgency.
   An ORDER may also be a function returning a sort key: projects get the
   project's session items, sessions get one item (see work_model.ec)."
  [opts]
  (if (wm/valid-triage-order? opts)
    (do (reset! *triage-order* opts) opts)
    (throw (str "set-triage-order!: unknown order " (pr-str opts)
                " — projects: :created :urgency :name; sessions: :created :opened :urgency"))))

(defn triage-state-path []
  (str (env-or "HOME" "/tmp") "/.local/state/" (env-or "STELLAR_PROFILE" "loom-mux") "/triage-state.json"))

(defn load-triage-state! []
  (let [p (triage-state-path)]
    (when (try (ec.io.fs/file? p) (catch _ false))
      (try
        (let [d (ec.data.codec.json/decode (ec.io.fs/read p))]
          (when (map? d)
            (when (map? (get d "tabs")) (reset! *triage-buckets* (get d "tabs")))
            (when (map? (get d "archived_inbox")) (reset! *archived-inbox* (get d "archived_inbox")))
            (when (map? (get d "read_threads")) (reset! *read-threads* (get d "read_threads")))
            (when (map? (get d "claimed_threads")) (reset! *claimed-threads* (get d "claimed_threads")))
            (when (map? (get d "tm_links")) (reset! *tm-links* (get d "tm_links")))
            (when (map? (get d "thread_assign")) (reset! *thread-assign* (get d "thread_assign")))
            (when (map? (get d "snoozed_threads")) (reset! *snoozed-threads* (get d "snoozed_threads")))
            (when (map? (get d "project_visits")) (reset! *project-visits* (get d "project_visits")))
            (when (contains? #{"project" "status"} (get d "triage_mode"))
              (reset! *triage-mode* (keyword (get d "triage_mode"))))))
        (catch _ nil)))))

(defn save-triage-state! []
  (let [p (triage-state-path)]
    (try
      (ec.io.fs/mkdir-p (parent-dir p))
      (ec.io.fs/write p (ec.data.codec.json/encode {:tabs @*triage-buckets*
                                      :archived_inbox @*archived-inbox*
                                      :read_threads @*read-threads*
                                      :claimed_threads @*claimed-threads*
                                      :tm_links @*tm-links*
                                      :thread_assign @*thread-assign*
                                      :snoozed_threads @*snoozed-threads*
                                      :project_visits @*project-visits*
                                      :triage_mode (name (if (= @*triage-mode* :parked) :project @*triage-mode*))}))
      (catch _ nil))))

(defn set-triage-bucket!
  "Set a tab's triage bucket: active | parked | archived, with optional 1-line note."
  ([tab-id bucket] (set-triage-bucket! tab-id bucket ""))
  ([tab-id bucket note]
   (let [tid (str tab-id)
         b (str (or bucket "active"))]
     (if (= b "active")
       (reset! *triage-buckets* (dissoc @*triage-buckets* tid))
       (reset! *triage-buckets* (assoc @*triage-buckets* tid {"bucket" b "note" (str (or note "")) "ts" (now-ms)})))
     (save-triage-state!)
     (emit-hook! :on-triage-bucket {:tab-id tid :bucket b :note (str (or note ""))})
     {:ok true :tab_id tid :bucket b :note (str (or note ""))})))

(defn work-inbox-bg! [args]
  (when (not= (ec.sys/env "LOOM_MUX_INBOX_MOCK") "1")
    (try (inbox-call :done (second args)) (catch _ nil))))

(defn archive-inbox-msg!
  "Archive (or unarchive if undo? is true) a Station Inbox message."
  ([msg-id] (archive-inbox-msg! msg-id false))
  ([msg-id undo?]
   (let [mid (str msg-id)]
     (if undo?
       (reset! *archived-inbox* (dissoc @*archived-inbox* mid))
       (do
         (reset! *archived-inbox* (assoc @*archived-inbox* mid (now-ms)))
         (work-inbox-bg! ["done" mid])))
     (save-triage-state!)
     {:ok true :id mid :archived (not undo?)})))

(defn initial-state [session theme rows cols]
  {:session session
   :theme (or theme "dark")
   :rows (max 6 rows)
   :cols (max 40 cols)
   :next-tab-id 1
   :next-pane-id 1
   :tabs []
   :active-tab nil
   :project-filter nil        ;; nil = All projects, or string project name
   :client-fd nil
   :client-buf ""
   :rpc-fds {}
   :prefix-mode false
   :overlay nil               ;; nil | {:kind :repl|:palette|:reply :buf "" :cursor 0 :result "" :target nil :sel 0}
   :status-msg nil
   :tab-hits []
   :work {:view :triage       ;; :triage | :inbox | :projects | custom
          :sel 0
          :focus :rail        ;; :rail | :stage
          :rail-collapsed? false
          :rail-width nil
          :pending-resize nil ;; {:pane-id id :rows r :cols c :due-ms t}
          :stage-rect nil
          :filter ""
          :filtering? false
          :messages []
          :messages-loaded? false
          :projects []
          :projects-loaded? false
          :subnav-hits []
          :rail-hits []
          :dragging-divider? false
          :right-scroll 0}
   :running true})

(defn find-tab [st tab-id]
  (first (filter #(= (:id %) tab-id) (:tabs st))))

(defn active-tab-obj [st]
  (or (find-tab st (:active-tab st)) (first (:tabs st))))

(defn active-pane-obj [tab]
  (when (and tab (not= (:kind tab) :work))
    (or (first (filter #(= (:id %) (:active-pane tab)) (:panes tab)))
        (first (:panes tab)))))

(defn visible-tabs [st]
  (let [pf (:project-filter st)
        tabs (:tabs st)]
    (if (or (nil? pf) (= pf ""))
      tabs
      (vec (filter #(or (= (:kind %) :work) (= (:project %) pf)) tabs)))))

(defn active-projects-list [st]
  (let [projs (distinct (filter #(and (string? %) (> (count %) 0))
                                (map :project (:tabs st))))]
    (vec projs)))

(defn find-tab-by-ref [st ref-val]
  (let [tabs (:tabs st)
        s (str ref-val)
        idx (parse-int-safe s -1)]
    (or (first (filter #(= (:id %) s) tabs))
        (first (filter #(= (:name %) s) tabs))
        (first (filter #(= (:herdr-pane %) s) tabs))
        (when (and (>= idx 1) (<= idx (count tabs)))
          (nth tabs (- idx 1))))))

(defn find-pane-by-ref [st ref-val]
  (let [s (str ref-val)
        tabs (:tabs st)]
    (or (some (fn [t]
                (when-let [hit (some #(when (= (:id %) s) %) (:panes t))]
                  {:tab t :pane hit}))
              tabs)
        (let [t (find-tab-by-ref st s)]
          (when (and t (not= (:kind t) :work))
            {:tab t :pane (active-pane-obj t)})))))

;; ── Live REPL Inspection & Scripting Helpers ─────────────────────────────────

(defn *tabs* [] (:tabs @*state*))
(defn *tab* [] (active-tab-obj @*state*))
(defn *pane* [] (active-pane-obj (active-tab-obj @*state*)))
(defn *projects* [] (get-in @*state* [:work :projects] []))
(defn *messages* [] (get-in @*state* [:work :messages] []))

(defn pane-text [pane-or-ref]
  (let [p (if (map? pane-or-ref)
            pane-or-ref
            (:pane (find-pane-by-ref @*state* pane-or-ref)))]
    (if (and p (:vt-id p))
      (ec.vt/format (:vt-id p) "plain" true)
      "")))

(defn grep-panes
  "Search across ALL open libghostty-vt pane buffers for a case-insensitive substring."
  [pattern]
  (let [st @*state*]
    (vec
      (reduce
        (fn [acc t]
          (if (= (:kind t) :work)
            acc
            (reduce
              (fn [acc2 p]
                (let [txt (ec.vt/format (:vt-id p) "plain" true)
                      lines (String/split txt "\n")
                      matches (vec (filter #(contains-ci? % pattern) lines))]
                  (if (> (count matches) 0)
                    (conj acc2 {:tab (:id t) :tab-name (:name t) :pane (:id p)
                                :project (:project t) :matches (vec (take 5 matches))})
                    acc2)))
              acc
              (:panes t))))
        []
        (:tabs st)))))

(defn send! [target text]
  (let [hit (if (map? target)
              {:pane target}
              (find-pane-by-ref @*state* target))]
    (if (and hit (:pane hit))
      (do (thaw-pane-if-frozen! (:pane hit)) (pty-send! (:pty-id (:pane hit)) text) true)
      false)))

;; ── Built-in Per-Harness Prompt & State Detectors ────────────────────────────

(defn infer-harness [cmd]
  (let [c (lower-str (path-basename (str (or cmd ""))))]
    (cond
      (contains-ci? c "claude") "claude"
      (contains-ci? c "codex") "codex"
      (or (contains-ci? c "agy") (contains-ci? c "herdr")) "agy"
      (contains-ci? c "gemini") "gemini"
      (contains-ci? c "opencode") "opencode"
      :else "shell")))

(defn infer-harness-from-text [s]
  (let [t (lower-str (str (or s "")))]
    (cond
      (contains-ci? t "claude") "claude"
      (contains-ci? t "codex") "codex"
      (or (contains-ci? t "agy") (contains-ci? t "herdr")) "agy"
      (contains-ci? t "gemini") "gemini"
      (contains-ci? t "opencode") "opencode"
      :else nil)))

(defn shell-proc-name? [nm]
  (let [c (lower-str (trim (str (or nm ""))))]
    (or (= c "") (= c "sh") (= c "bash") (= c "zsh") (= c "fish") (= c "dash") (= c "ash") (= c "nu") (= c "elvish"))))

(defn read-proc-stat [pid]
  (try
    ;; comm may itself contain ")", so the fields start after the last one.
    ;; String/split is native; walking 300 chars one subs at a time was the
    ;; bulk of the once-a-second /proc scan.
    (let [raw (str (ec.io.fs/read (str "/proc/" pid "/stat")))
          pieces (String/split raw ")")]
      (when (> (count pieces) 1)
        (let [after (trim (last pieces))
              parts (vec (filter #(> (count %) 0) (String/split after " ")))]
          (when (>= (count parts) 13)
            {:state (nth parts 0)
             :tpgid (parse-int-safe (nth parts 5) -1)
             :cpu-ticks (+ (parse-int-safe (nth parts 11) 0)
                           (parse-int-safe (nth parts 12) 0))}))))
    (catch _ nil)))

(defn read-proc-children [pid]
  (try
    (let [raw (trim (str (ec.io.fs/read (str "/proc/" pid "/task/" pid "/children"))))]
      (if (= (count raw) 0)
        []
        (vec (keep (fn [tok]
                     (let [n (parse-int-safe tok 0)]
                       (when (> n 0) n)))
                   (String/split raw " ")))))
    (catch _ [])))

(defn read-proc-cmd [pid]
  (let [comm (try (trim (str (ec.io.fs/read (str "/proc/" pid "/comm")))) (catch _ ""))
        cmdline (try
                  (let [raw (str (ec.io.fs/read (str "/proc/" pid "/cmdline")))]
                    (join " " (filter #(> (count %) 0) (String/split raw "\u0000"))))
                  (catch _ ""))]
    {:pid pid :comm comm :cmdline cmdline}))

(defn collect-proc-tree [root-pid max-depth]
  (loop [queue [[root-pid 0]] seen #{} acc []]
    (if (or (empty? queue) (>= (count acc) 14))
      acc
      (let [[pid depth] (first queue)
            rest-q (vec (rest queue))]
        (if (or (<= pid 0) (contains? seen pid))
          (recur rest-q seen acc)
          (let [st (read-proc-stat pid)
                ci (read-proc-cmd pid)
                entry (merge ci (or st {:state "" :tpgid -1 :cpu-ticks 0}))
                kids (if (< depth max-depth)
                       (mapv (fn [k] [k (+ depth 1)]) (read-proc-children pid))
                       [])]
            (recur (into rest-q kids) (conj seen pid) (conj acc entry))))))))

(defn inspect-pane-proc [pane]
  (let [root-pid (parse-int-safe (:pid pane) 0)
        base-harness (infer-harness (:cmd pane))]
    (if (<= root-pid 0)
      {:harness (or (:harness pane) base-harness) :fg-proc "" :fg-cmd "" :cpu-ticks 0 :has-kids? false :fg-active? false}
      (let [root-st (read-proc-stat root-pid)
            tpgid (or (:tpgid root-st) -1)
            fg-root (if (and (> tpgid 0) (not= tpgid root-pid)) tpgid root-pid)
            tree (collect-proc-tree fg-root 3)
            fg-head (first tree)
            detected-agent (first
                             (keep (fn [e]
                                     (or (infer-harness-from-text (:comm e))
                                         (infer-harness-from-text (:cmdline e))))
                                   tree))
            live-harness (cond
                           (some? detected-agent) detected-agent
                           (not= base-harness "shell") base-harness
                           :else "shell")
            fg-active? (and (> tpgid 0) (not= tpgid root-pid))
            fg-proc (cond
                      (some? detected-agent) detected-agent
                      fg-active? (let [cm (str (or (:comm fg-head) ""))]
                                   (if (and (shell-proc-name? cm) (> (count tree) 1))
                                     (or (first (keep #(when (not (shell-proc-name? (:comm %))) (:comm %)) (rest tree))) cm)
                                     cm))
                      (not= base-harness "shell") base-harness
                      :else "")
            fg-cmd (if (some? fg-head) (str (or (:cmdline fg-head) (:comm fg-head) "")) "")
            total-cpu (reduce + 0 (map #(or (:cpu-ticks %) 0) tree))
            has-kids? (or (> (count (read-proc-children fg-root)) 0)
                          (and (= fg-root root-pid) (> (count (read-proc-children root-pid)) 0)))
            agent (conv/agent-process tree)]
        {:harness live-harness
         :agent-pid (:pid agent)
         :fg-proc fg-proc
         :fg-cmd fg-cmd
         :cpu-ticks total-cpu
         :has-kids? has-kids?
         :fg-active? (or fg-active? (not= live-harness "shell"))}))))

(defn- read-trimmed-file [path]
  (try (trim (str (ec.io.fs/read path))) (catch _ nil)))

(defn- freeze-path-frozen? [fp]
  (and (string? fp) (> (count fp) 0) (= "1" (read-trimmed-file fp))))

(defn- find-agy-session-for-pids [pid-set]
  (let [xdg (or (ec.sys/env "XDG_RUNTIME_DIR") "/run/user/1000")
        dir (str xdg "/work-agy")
        files (try (ec.io.fs/ls dir) (catch _ []))]
    (first
      (keep
        (fn [fname]
          (let [f (str fname)]
            (when (and (> (count f) 4) (= (subs f (- (count f) 4)) ".pid"))
              (let [sid (subs f 0 (- (count f) 4))
                    raw (read-trimmed-file (str dir "/" f))
                    pid (parse-int-safe (str raw) -1)]
                (when (and (= (count sid) 32) (contains? pid-set pid))
                  {:kind :agy
                   :sid sid
                   :freeze-path (str "/sys/fs/cgroup/system.slice/work-agy-session-" sid ".service/cgroup.freeze")})))))
        files))))

(defn- find-ecinit-unit-for-pids [pid-set]
  (first
    (keep
      (fn [pid]
        (when-let [cg (read-trimmed-file (str "/proc/" pid "/cgroup"))]
          (let [idx (index-of cg "/ecinit/")]
            (when (and (some? idx) (>= idx 0))
              (let [rel (subs cg (+ (or (index-of cg "0::") -3) 3))
                    unit (subs cg (+ idx 8))
                    unit (if-let [nl (index-of unit "\n")] (subs unit 0 nl) unit)
                    fp (str "/sys/fs/cgroup" (if-let [nl (index-of rel "\n")] (subs rel 0 nl) rel) "/cgroup.freeze")]
                (when (and (> (count unit) 0) (ec.io.fs/exists? fp))
                  {:kind :ecinit :unit unit :freeze-path fp}))))))
      pid-set)))

(defn pane-freeze-target [pane]
  (let [root-pid (or (:pid pane) -1)]
    (if (<= root-pid 0)
      nil
      (let [tree (collect-proc-tree root-pid 4)
            pids (into #{root-pid} (keep :pid tree))]
        (or (find-agy-session-for-pids pids)
            (find-ecinit-unit-for-pids pids))))))

(defn thaw-pane-if-frozen! [pane]
  (when pane
    ;; A completed scan with no target is a cache hit too. Known targets
    ;; still check the live cgroup flag on every input.
    (let [tgt (if (:freeze-sig pane) (:freeze-target pane) (pane-freeze-target pane))]
      (when (and tgt (freeze-path-frozen? (:freeze-path tgt)))
        (try
          (cond
            (= (:kind tgt) :agy)
            (ec.sys/cmd "agy" ["thaw" (:sid tgt)])
            (= (:kind tgt) :ecinit)
            (ec.sys/cmd "ecctl" ["thaw" (:unit tgt)]))
          (catch _ nil))
        true))))

(defn thaw-all-attached-panes! []
  (let [st @*state*]
    (reduce
      (fn [n tab]
        (reduce (fn [acc p] (if (thaw-pane-if-frozen! p) (+ acc 1) acc)) n (:panes tab)))
      0 (:tabs st))))

(defn resolve-ready-state [cur-st]
  (if (or (= cur-st "working") (= cur-st "done"))
    "done"
    "idle"))

(defn detect-prompt-state [pane plain-text]
  (let [ls (vec (filter #(> (count (trim %)) 0) (String/split (str (or plain-text "")) "\n")))
        n (count ls)
        tail-lines (join "\n" (if (> n 14) (subvec ls (- n 14)) ls))
        ;; Normalize each window once. Custom detectors still see original case.
        tail-lower (lower-str tail-lines)
        footer-lower (lower-str (join "\n" (if (> n 3) (subvec ls (- n 3)) ls)))
        recent (if (> n 6) (subvec ls (- n 6)) ls)
        recent-lower (lower-str (join "\n" recent))
        custom (first
                 (keep (fn [[_ f]]
                         (try (f pane tail-lines) (catch _ nil)))
                       @*detectors*))]
    (or custom
        (cond
          (and (= (:harness pane) "codex") (conv/codex-interrupt? tail-lower)) "working"

          (some #(some? (index-of tail-lower %))
                ["allow once" "allow always" "yes, allow" "no, and tell"
                 "do you want to proceed?" "approve this" "[y/n]" "(y/n)"
                 "press enter to continue" "waiting for input"])
          "blocked"

          (or (some? (index-of footer-lower "esc to cancel"))
              (some? (index-of footer-lower "esc to interrupt"))
              (some? (index-of footer-lower "ctrl+c to interrupt")))
          "working"

          (or (some? (index-of footer-lower "? for shortcuts"))
              (some? (index-of footer-lower "type your message"))
              ;; Claude reuses the spinner glyph in its finished-turn summary.
              (and (= (:harness pane) "claude")
                   (some #(and (starts-with? (trim %) "✻ ")
                               (contains-ci? % " · done "))
                         recent)))
          "ready"

          (some #(some? (index-of recent-lower %))
                ["working..." "thinking" "generating" "reasoning" "streaming"
                 "⠋" "⠙" "⠹" "⠸" "⠼" "⠴" "⠦" "⠧" "⠇" "⠏" "⣾" "⣽" "⣻" "⢿" "⡿" "⣟" "⣯" "⣷"
                 "✳ " "✶ " "✢ " "✽ " "✻ "])
          "working"

          :else nil))))

;; ── Layout Geometry Computation ──────────────────────────────────────────────

(defn compute-pane-rects [tab total-rows total-cols]
  (let [panes (:panes tab)
        n (count panes)
        body-rows (max 1 (- total-rows 1))
        layout (or (:layout tab) :single)]
    (cond
      (= (:kind tab) :work) []
      (<= n 0) []
      (= n 1)
      [(assoc (first panes) :rect {:top 2 :left 1 :rows body-rows :cols total-cols})]

      (= layout :hsplit)
      (let [dividers (- n 1)
            usable (max n (- body-rows dividers))
            base-h (quot usable n)
            rem-h (- usable (* base-h n))]
        (loop [i 0 cur-top 2 acc []]
          (if (>= i n)
            acc
            (let [h (max 1 (+ base-h (if (< i rem-h) 1 0)))
                  p (nth panes i)]
              (recur (+ i 1)
                     (+ cur-top h 1)
                     (conj acc (assoc p :rect {:top cur-top :left 1 :rows h :cols total-cols})))))))

      :else
      (let [dividers (- n 1)
            usable (max n (- total-cols dividers))
            base-w (quot usable n)
            rem-w (- usable (* base-w n))]
        (loop [i 0 cur-left 1 acc []]
          (if (>= i n)
            acc
            (let [w (max 1 (+ base-w (if (< i rem-w) 1 0)))
                  p (nth panes i)]
              (recur (+ i 1)
                     (+ cur-left w 1)
                     (conj acc (assoc p :rect {:top 2 :left cur-left :rows body-rows :cols w}))))))))))

(defn resize-tab-panes! [tab total-rows total-cols]
  (if (= (:kind tab) :work)
    tab
    (let [old-rects (into {} (map (fn [p] [(:id p) (:rect p)]) (:panes tab)))
          laid-out (compute-pane-rects tab total-rows total-cols)]
      (doseq [p laid-out]
        (let [r (:rect p)
              prev (get old-rects (:id p))]
          (when (or (nil? prev)
                    (not= (:rows prev) (:rows r))
                    (not= (:cols prev) (:cols r)))
            (ec.pty/resize (:pty-id p) (:rows r) (:cols r))
            (ec.vt/resize (:vt-id p) (:rows r) (:cols r)))))
      (assoc tab :panes laid-out))))

(defn resize-all-tabs! [rows cols]
  (let [st @*state*
        r (max 6 rows)
        c (max 20 cols)
        new-tabs (vec (map #(resize-tab-panes! % r c) (:tabs st)))]
    (reset! *state* (assoc st :rows r :cols c :tabs new-tabs))
    (let [st2 @*state*
          tab (active-tab-obj st2)]
      (when (and tab (= (:kind tab) :work))
        (when-let [staged (work-staged-entry st2)]
          (let [m (work-layout-metrics st2)]
            (resize-stage-pane-now! (:id (:pane staged)) (:stage-rows m) (:stage-cols m))))))))

;; ── Pane & Tab Lifecycle ─────────────────────────────────────────────────────

(defn default-shell []
  (env-or "SHELL" "/bin/sh"))

;; ── Pane lifetime outside the daemon ─────────────────────────────────────────
;; Under a service manager every pane runs in its own scope, so stopping,
;; restarting or killing the daemon (or its unit) never touches the shells and
;; agents inside. Each PTY master is deposited in the unit's fd store, so the
;; next daemon re-adopts every pane: an upgrade is a plain restart.

(def *supervised* (atom nil))

(defn supervised? []
  (when (nil? @*supervised*)
    (reset! *supervised* (boolean (and (some? (ec.sys/env "NOTIFY_SOCKET"))
                                       (not= (ec.sys/env "LOOM_MUX_PANE_SCOPES") "0")
                                       (some? (ec.sys/find-exec "systemd-run"))))))
  @*supervised*)

(defn pane-launch [session pane-id cmd args]
  (if (supervised?)
    ["systemd-run" (into ["--user" "--scope" "--quiet" "--collect"
                          (str "--unit=loom-" session "-" pane-id "-" (now-ms))
                          "--" cmd]
                         (or args []))]
    [cmd (or args [])]))

(def *fdstore* (atom #{}))
(def *fdstore-meta* (atom ""))

(defn fdstore-name [pane-id] (str "loom-" pane-id))

(defn fdstore-put! [pane]
  (try
    (ec.sd/notify (str "FDSTOREREMOVE=1\nFDNAME=" (fdstore-name (:id pane))) [])
    (when (ec.sd/notify (str "FDSTORE=1\nFDPOLL=0\nFDNAME=" (fdstore-name (:id pane))) [(:pty-id pane)])
      (swap! *fdstore* conj (:id pane)))
    (catch _ nil)))

(defn fdstore-drop! [pane-id]
  (try (ec.sd/notify (str "FDSTOREREMOVE=1\nFDNAME=" (fdstore-name pane-id)) []) (catch _ nil))
  (swap! *fdstore* disj pane-id))

(defn spawn-pane! [cmd args cwd rows cols meta-map]
  (let [st @*state*
        pid-num (:next-pane-id st)
        pane-id (str "p" pid-num)
        ;; Reserve a display name before the PTY starts. The task compositor
        ;; can appear later, without changing a running shell's environment.
        task-id (or (:task-id meta-map) (str (ec.sys/pid) "p" pid-num "x" (now-ms)))
        r (max 1 rows)
        c (max 1 cols)
        sock (socket-path-for (:session st))
        resolved-cwd (or cwd (ec.sys/cwd))
        harness (or (:harness meta-map) (infer-harness cmd))
        project (or (:project meta-map) (path-basename resolved-cwd))
        env-map (merge {"LOOM_MUX" "1"
                        "LOOM_MUX_SESSION" (:session st)
                        "LOOM_MUX_SOCKET" sock
                        "LOOM_MUX_PANE" pane-id
                        "LOOM_MUX_PROJECT" project
                        "LOOM_MUX_HARNESS" harness}
                       ;; GUI programs started in the pane open in the desktop.
                       (if (= "1" (ec.sys/env "LOOMUX_TASK_WINDOWS"))
                         {"WAYLAND_DISPLAY" (str "wayland-loom-task-" task-id)
                          "XDG_RUNTIME_DIR" (desktop/runtime-dir)}
                         (desktop/live-pane-env))
                       (or (:env meta-map) {}))
        opts (cond-> {:rows r :cols c :env env-map}
               (and (string? resolved-cwd) (> (count resolved-cwd) 0)) (assoc :cwd resolved-cwd))
        [launch-cmd launch-args] (pane-launch (:session st) pane-id cmd args)
        proc (ec.pty/spawn launch-cmd launch-args opts)
        vt-id (ec.vt/new r c)]
    (reset! *state* (assoc @*state* :next-pane-id (+ pid-num 1)))
    (fdstore-put! {:id pane-id :pty-id (:id proc)})
    {:id pane-id
     :task-id task-id
     :pty-id (:id proc)
     :pid (:pid proc)
     :vt-id vt-id
     :cmd cmd
     :args (or args [])
     :cwd resolved-cwd
     :harness harness
     :yolo (boolean (:yolo meta-map))
     :project project
     :station-thread (:station-thread meta-map)
     :started-at (now-ms)
     :last-activity (now-ms)
     :title ""
     :state "idle"
     :fg-proc (if (not= harness "shell") harness "")
     :fg-cmd cmd
     :cpu-ticks 0
     :exit-code nil
     :alt-screen false
     :mouse-tracking false
     :rect {:top 2 :left 1 :rows r :cols c}}))

(defn create-work-tab! []
  (let [st @*state*
        tid-num (:next-tab-id st)
        tab-id (str "t" tid-num)
        tab {:id tab-id
             :name "Work"
             :kind :work
             :project nil
             :layout :single
             :panes []
             :active-pane nil
             :herdr-pane nil
             :unread false}]
    (reset! *state*
      (-> st
          (assoc :next-tab-id (+ tid-num 1))
          (update :tabs conj tab)
          (assoc :active-tab tab-id)))
    tab))

(defn tab-title [tab title]
  (if (:job-id tab)
    (str "⚙ " (String/replace (str title) #"^(⚙\s*)+" ""))
    (str title)))

(defn create-tab! [name cmd args cwd focus? herdr-pane meta-map]
  (let [st @*state*
        tid-num (:next-tab-id st)
        tab-id (str "t" tid-num)
        resolved-cwd (or cwd (ec.sys/cwd))
        project (or (:project meta-map) (path-basename resolved-cwd))
        tab-name (if (and (string? name) (> (count name) 0))
                   name
                   (str "shell-" tid-num))
        body-rows (max 1 (- (:rows st) 1))
        pane (spawn-pane! (or cmd (default-shell)) (or args []) resolved-cwd body-rows (:cols st)
                          (assoc (or meta-map {}) :project project))
        tab {:id tab-id
             :name (tab-title meta-map tab-name)
             :job-id (:job-id meta-map)
             :kind :pty
             :project project
             :harness (:harness pane)
             :station-thread (:station-thread meta-map)
             :layout :single
             :panes [pane]
             :active-pane (:id pane)
             :herdr-pane herdr-pane
             :unread false}
        s-now @*state*
        s2 (-> s-now
               (assoc :next-tab-id (+ tid-num 1))
               (update :tabs conj tab))]
    (reset! *state* (if (or (nil? (:active-tab s2)) (and focus? (nil? (work-tab s2))))
                      (assoc s2 :active-tab tab-id)
                      s2))
    (emit-hook! :on-tab-create tab)
    (try (record-project-visit! resolved-cwd) (catch _ nil))
    ;; A new session opens where sessions are seen: staged in Triage.
    (when (and focus? (work-tab @*state*))
      (stage-tab! tab-id))
    tab))

(defn split-active-tab! [direction cmd args cwd]
  (let [st @*state*
        tab (active-tab-obj st)]
    (when (and tab (not= (:kind tab) :work))
      (let [new-layout (if (= direction :h) :hsplit :vsplit)
            pane (spawn-pane! (or cmd (default-shell)) (or args []) (or cwd (:cwd (active-pane-obj tab)))
                              (max 1 (- (:rows st) 1)) (:cols st)
                              {:project (:project tab) :task-id (:task-id (first (:panes tab)))})
            updated-tab (-> tab
                            (assoc :layout new-layout)
                            (update :panes conj pane)
                            (assoc :active-pane (:id pane)))
            resized (resize-tab-panes! updated-tab (:rows st) (:cols st))
            s @*state*]
        (reset! *state* (assoc s :tabs (vec (map #(if (= (:id %) (:id tab)) resized %) (:tabs s)))))
        pane))))

(defn close-pane-resources! [pane]
  (when pane
    (fdstore-drop! (:id pane))
    (try (ec.pty/close (:pty-id pane)) (catch _ nil))
    (try (ec.vt/free (:vt-id pane)) (catch _ nil))))

(defn restore-rail-after-close!
  "Follow the closest surviving session in the old rail order. Leave input
   on the rail so keystrokes for an exited PTY cannot reach its neighbour."
  [before closed]
  (let [wk (:work before)
        ids (set (map :id closed))
        pin (when (= :stage (:focus wk)) (:stage-pane-id wk))]
    (when (and (= :triage (:view wk)) (or (nil? pin) (contains? ids pin)))
      (let [items (work-view-items before)
            idx (if pin (work-selection-index wk items) (:idx (anchored-work-selection wk items)))
            pos (or idx (:sel wk) 0)]
        (when (or pin (and idx (contains? ids (:pane-id (nth items idx)))))
          (let [session-at (fn [i]
                             (when (and (>= i 0) (< i (count items)))
                               (let [it (nth items i)]
                                 (when (and (not (:notif? it)) (not (contains? ids (:pane-id it)))) it))))
                neighbour (loop [d 0]
                            (when (<= d (max pos (count items)))
                              (or (session-at (+ pos d)) (session-at (- pos d)) (recur (+ d 1)))))
                key (work-item-key :triage neighbour)]
            (swap! *state* update :work assoc :focus :rail :stage-pane-id nil
                   :rail-collapsed? false :pending-resize nil :right-scroll 0
                   :sel pos :sel-key-at pos :sel-key key)))))))

(defn close-pane! [tab-id pane-id]
  (let [st @*state*
        tab (find-tab st tab-id)]
    (when (and tab (not= (:kind tab) :work))
      (let [target (first (filter #(= (:id %) pane-id) (:panes tab)))
            remaining (vec (filter #(not= (:id %) pane-id) (:panes tab)))]
        (close-pane-resources! target)
        (restore-rail-after-close! st [target])
        (if (empty? remaining)
          (let [rem-tabs (vec (filter #(not= (:id %) tab-id) (:tabs st)))
                next-active (if (= (:active-tab st) tab-id)
                              (:id (first rem-tabs))
                              (:active-tab st))]
            (reset! *state* (assoc @*state* :tabs rem-tabs :active-tab next-active))
            (emit-hook! :on-tab-close tab)
            (when (empty? rem-tabs)
              (create-tab! "shell" (default-shell) [] nil true nil nil)))
          (let [next-pane (if (= (:active-pane tab) pane-id)
                            (:id (first remaining))
                            (:active-pane tab))
                updated (-> tab
                            (assoc :panes remaining)
                            (assoc :active-pane next-pane)
                            (assoc :layout (if (= 1 (count remaining)) :single (:layout tab))))
                resized (resize-tab-panes! updated (:rows st) (:cols st))
                s @*state*]
            (reset! *state* (assoc s :tabs (vec (map #(if (= (:id %) tab-id) resized %) (:tabs s)))))))))))

(defn close-tab! [tab-id]
  (let [st @*state*
        tab (find-tab st tab-id)]
    (when (and tab (not= (:kind tab) :work))
      (doseq [p (:panes tab)]
        (close-pane-resources! p))
      (restore-rail-after-close! st (:panes tab))
      (let [rem-tabs (vec (filter #(not= (:id %) tab-id) (:tabs st)))
            next-active (if (= (:active-tab st) tab-id)
                          (:id (first rem-tabs))
                          (:active-tab st))]
        (reset! *state* (assoc @*state* :tabs rem-tabs :active-tab next-active))
        (emit-hook! :on-tab-close tab)
        (when (empty? rem-tabs)
          (create-tab! "shell" (default-shell) [] nil true nil nil))))))

(defn work-tab
  "The native Work tab, nil when the daemon runs without one (LOOM_MUX_NO_WORK_TAB)."
  [st]
  (first (filter #(= (:kind %) :work) (:tabs st))))

(defn focus-tab!
  "Bring a tab forward. Sessions have no window of their own: they live in
   Triage, so a session's tab is staged there. Only the Work tab (or any tab
   when there is no Work tab) becomes the active tab."
  [tab-id]
  (let [st @*state*
        target (find-tab st tab-id)]
    (if (and target (not= (:kind target) :work) (work-tab st))
      (stage-tab! tab-id)
      (activate-tab! tab-id))))

(defn activate-tab! [tab-id]
  (let [st @*state*
        target (find-tab st tab-id)]
    (when target
      (doseq [p (:panes target)] (thaw-pane-if-frozen! p))
      (let [tabs2 (vec (map (fn [t]
                              (if (= (:id t) tab-id)
                                (let [t2 (assoc t :unread false)]
                                  (if (not= (:kind t2) :work)
                                    (resize-tab-panes! t2 (:rows st) (:cols st))
                                    t2))
                                t))
                            (:tabs st)))]
        (reset! *state* (cond-> (assoc st :active-tab tab-id :tabs tabs2 :prefix-mode false)
                          (= (:kind target) :work) (assoc-in [:work :focus] :rail)))))))

(defn cycle-session!
  "Alt+←/→: the previous/next session in rail order. Inside a session the
   neighbour opens; on the rail the cursor moves."
  [delta]
  (let [wt (work-tab @*state*)
        in-session? (and (= (:active-tab @*state*) (:id wt)) (= (get-in @*state* [:work :focus]) :stage))]
    (activate-tab! (:id wt))
    (when (not= (get-in @*state* [:work :view]) :triage)
      (set-work-view! :triage))
    (let [st @*state*
          wk (:work st)
          items (work-view-items st)
          n (count items)]
      (when (> n 0)
        (let [cur (or (work-selection-index wk items) 0)
              nxt (mod (+ cur delta n) n)]
          (reset! *state* (-> st (assoc-in [:work :sel] nxt) (assoc-in [:work :stage-pane-id] nil)
                              (assoc-in [:work :focus] :rail)))
          (if in-session?
            (focus-work-stage!)
            (let [m (work-layout-metrics @*state*)]
              (schedule-stage-resize! (:pane-id (nth items nxt)) (:stage-rows m) (:stage-cols m) 120))))))))

(defn cycle-tab! [delta]
  (if (work-tab @*state*)
    (cycle-session! delta)
    (cycle-plain-tab! delta)))

(defn cycle-plain-tab! [delta]
  (let [st @*state*
        tabs (visible-tabs st)
        n (count tabs)]
    (when (> n 1)
      (let [cur-idx (loop [i 0]
                      (cond
                        (>= i n) 0
                        (= (:id (nth tabs i)) (:active-tab st)) i
                        :else (recur (+ i 1))))
            next-idx (mod (+ cur-idx delta n) n)]
        (focus-tab! (:id (nth tabs next-idx)))))))

(defn cycle-pane! []
  (let [st @*state*
        tab (active-tab-obj st)]
    (when (and tab (not= (:kind tab) :work) (> (count (:panes tab)) 1))
      (let [panes (:panes tab)
            n (count panes)
            cur-idx (loop [i 0]
                      (cond
                        (>= i n) 0
                        (= (:id (nth panes i)) (:active-pane tab)) i
                        :else (recur (+ i 1))))
            next-p (:id (nth panes (mod (+ cur-idx 1) n)))]
        (reset! *state*
          (assoc st :tabs (vec (map #(if (= (:id %) (:id tab)) (assoc % :active-pane next-p) %)
                                    (:tabs st)))))))))

(defn cycle-project-filter! []
  (let [st @*state*
        projs (active-projects-list st)
        cur (:project-filter st)]
    (if (empty? projs)
      (reset! *state* (assoc st :project-filter nil :status-msg "Projects: all"))
      (let [next-p (if (nil? cur)
                     (first projs)
                     (let [idx (loop [i 0]
                                 (cond
                                   (>= i (count projs)) -1
                                   (= (nth projs i) cur) i
                                   :else (recur (+ i 1))))]
                       (if (or (< idx 0) (>= (+ idx 1) (count projs)))
                         nil
                         (nth projs (+ idx 1)))))]
        (reset! *state* (assoc st :project-filter next-p
                               :status-msg (if next-p (str "Project: " next-p) "Projects: all")))))))

;; ── Saved Layouts (Wave 3) ───────────────────────────────────────────────────

(defn layouts-dir [] (str (config-dir) "/layouts"))

(defn save-layout! [layout-name]
  (let [st @*state*
        clean (trim (str (or layout-name "default")))
        dir (layouts-dir)
        path (str dir "/" clean ".json")
        spec {:name clean
              :tabs (vec
                      (keep
                        (fn [t]
                          (when (not= (:kind t) :work)
                            {:name (:name t) :job_id (:job-id t)
                             :project (:project t)
                             :layout (name (or (:layout t) :single))
                             :panes (vec (map (fn [p]
                                                {:cmd (:cmd p)
                                                 :args (:args p)
                                                 :cwd (:cwd p)
                                                 :harness (:harness p)})
                                              (:panes t)))}))
                        (:tabs st)))}]
    (ec.io.fs/mkdir-p dir)
    (ec.io.fs/write path (ec.data.codec.json/encode spec))
    (reset! *state* (assoc @*state* :status-msg (str "Saved layout: " clean)))
    {:ok true :name clean :path path :tabs (count (:tabs spec))}))

(defn list-layouts []
  (let [dir (layouts-dir)]
    (if (ec.io.fs/dir? dir)
      (vec (keep (fn [f]
                   (let [n (str f)]
                     (when (ends-with? n ".json")
                       (subs n 0 (- (count n) 5)))))
                 (ec.io.fs/ls dir)))
      [])))

(defn load-layout! [layout-name]
  (let [clean (trim (str (or layout-name "default")))
        path (str (layouts-dir) "/" clean ".json")]
    (if (not (ec.io.fs/file? path))
      {:ok false :error (str "layout not found: " clean)}
      (let [spec (ec.data.codec.json/decode (str (ec.io.fs/read path)))
            tabs (or (get spec "tabs") [])]
        (doseq [t tabs]
          (let [panes (or (get t "panes") [])
                p0 (first panes)]
            (when p0
              (create-tab! (get t "name")
                           (or (get p0 "cmd") (default-shell))
                           (or (get p0 "args") [])
                           (get p0 "cwd")
                           true
                           nil
                           {:job-id (get t "job_id") :project (get t "project") :harness (get p0 "harness")})
              (let [dir-kw (if (= (get t "layout") "hsplit") :h :v)]
                (doseq [px (rest panes)]
                  (split-active-tab! dir-kw (or (get px "cmd") (default-shell))
                                     (or (get px "args") []) (get px "cwd")))))))
        (reset! *state* (assoc @*state* :status-msg (str "Loaded layout: " clean)))
        {:ok true :name clean :restored (count tabs)}))))

;; ── Work Tab Data Loaders (Fast In-Memory Cache) ─────────────────────────────

(declare propose-inbox-threads!)

(defn accept-messages! [res]
  (let [msgs (vec (or (when (map? res) (get res "messages")) []))
        st @*state*]
    (reset! *state* (-> st
                        (assoc-in [:work :messages] msgs)
                        (assoc-in [:work :messages-loaded?] true)
                        (assoc-in [:work :inbox-viewer] (when (map? res) (get res "viewer")))
                        (assoc-in [:work :handled-threads]
                                  (set (keep (fn [[tid v]] (when (= "handled" (get v "status")) tid))
                                             (or (when (map? res) (get res "states")) {}))))))
    (try (ingest-inbox-actions! msgs) (catch _ nil))
    (try (propose-inbox-threads!) (catch _ nil))
    (count msgs)))

(defn refresh-messages! []
  (try (accept-messages! (inbox-call :list nil))
       (catch e (set-status-msg! (str "Inbox: " e)) 0)))

(defn git-brief [dir]
  (try
    (let [head-path (str dir "/.git/HEAD")]
      (if (ec.io.fs/file? head-path)
        (let [raw (trim (str (ec.io.fs/read head-path)))
              branch (if (starts-with? raw "ref: refs/heads/")
                       (subs raw 16 (count raw))
                       (if (> (count raw) 7) (subs raw 0 7) raw))]
          {:branch branch :dirty 0})
        {:branch "" :dirty 0}))
    (catch _ {:branch "" :dirty 0})))

(defn focused-cwd
  "The folder you are looking at: the session under the Triage cursor (or the
   one you are in), else the active pane, else ~/code/products."
  []
  (let [st @*state*
        tab (when st (active-tab-obj st))
        pane (cond
               (nil? tab) nil
               (= (:kind tab) :work) (try (:pane (work-staged-entry st)) (catch _ nil))
               :else (active-pane-obj tab))
        c (when pane (str (or (:cwd pane) "")))]
    (if (> (count c) 0) c (str (home-dir) "/code/products"))))

(defn focused-project []
  (let [st @*state*
        tab (when st (active-tab-obj st))
        tab (if (and tab (= (:kind tab) :work)) (try (:tab (work-staged-entry st)) (catch _ nil)) tab)]
    (if (and tab (not= (:kind tab) :work) (:project tab) (> (count (str (:project tab))) 0))
      (str (:project tab))
      (path-basename (focused-cwd)))))

(defn- is-git-repo? [dir]
  (let [g (str dir "/.git")]
    (or (try (ec.io.fs/dir? g) (catch _ false))
        (try (ec.io.fs/file? g) (catch _ false)))))

(defn- fast-git-branch [dir]
  (try
    (let [hd (trim (str (ec.io.fs/read (str dir "/.git/HEAD"))))]
      (if (starts-with? hd "ref: refs/heads/")
        (subs hd 16 (count hd))
        (if (> (count hd) 8) (subs hd 0 8) hd)))
    (catch _ "")))

(defn- git-touched-ms
  "When the checkout's index last changed (commits, checkouts, adds), in ms."
  [dir]
  (let [r (try (ec.io.fs/stat (str dir "/.git/index")) (catch _ nil))
        m (when (and (vector? r) (= :ok (first r))) (second r))]
    (if (and (map? m) (number? (:mtime m))) (* 1000 (:mtime m)) 0)))

;; Projects are found where work happens, not at a fixed depth: the folders
;; agent sessions ran in (Claude Code and Codex logs, resolved to their
;; checkout), Loom's own visits, open panes, and every checkout under ~/code
;; and ~/projects however deep it sits. A scan stops descending at a checkout,
;; skips dot/build folders and retired worktrees, and has a folder budget.

(def scan-skip #{"node_modules" "target" "dist" "result" "build" "vendor" "__pycache__"})
(def scan-max-depth 8)
(def scan-dir-budget 6000)

(defn- project-entry [full category]
  (let [e (path-basename full)]
    {:name e :category (or category "")
     :label (if (and category (> (count category) 0)) (str category "/" e) e)
     :path full :branch (fast-git-branch full) :dirty false
     :touched-ms (git-touched-ms full)}))

(defn- scan-git-repos [root category depth budget]
  (if (or (<= depth 0) (<= @budget 0) (not (try (ec.io.fs/dir? root) (catch _ false))))
    []
    (reduce
      (fn [acc entry]
        (let [e (str entry)
              full (str root "/" e)]
          (cond
            (or (starts-with? e ".") (contains? scan-skip e) (<= @budget 0)) acc
            (not (try (ec.io.fs/dir? full) (catch _ false))) acc
            (is-git-repo? full) (conj acc (project-entry full category))
            (try (ec.io.fs/exists? (str full "/RETIRED-WORKTREE.txt")) (catch _ false)) acc
            :else (do (swap! budget - 1)
                      (into acc (scan-git-repos full e (- depth 1) budget))))))
      []
      (try (ec.io.fs/ls root) (catch _ [])))))

(defn git-root-of
  "The checkout that owns `dir` (walking up), or nil outside one / at $HOME."
  [dir]
  (let [h (home-dir)]
    (loop [d (str (or dir ""))]
      (cond
        (or (< (count d) 2) (= d h) (not (starts-with? d "/"))) nil
        (is-git-repo? d) d
        :else (let [parent (parent-dir d)]
                (if (= parent d) nil (recur parent)))))))

(def agent-activity-script
  "cd \"$HOME\" 2>/dev/null || exit 0
if [ -d .claude/projects ]; then
  for d in .claude/projects/*/; do
    f=$(ls -t \"$d\"*.jsonl 2>/dev/null | head -n1)
    [ -n \"$f\" ] || continue
    cwd=$(grep -m1 -o '\"cwd\":\"[^\"]*\"' \"$f\" | head -n1 | cut -d'\"' -f4)
    [ -n \"$cwd\" ] || continue
    find \"$d\" -maxdepth 1 -name '*.jsonl' -mtime -90 -printf '%Ts\\n' 2>/dev/null |
      while read -r t; do printf '%s %s\\n' \"$t\" \"$cwd\"; done
  done
fi
if [ -d .codex/sessions ]; then
  find .codex/sessions -name '*.jsonl' -mtime -90 -printf '%Ts %p\\n' 2>/dev/null |
    while read -r t f; do
      cwd=$(head -c 8000 \"$f\" | grep -m1 -o '\"cwd\":\"[^\"]*\"' | cut -d'\"' -f4)
      [ -n \"$cwd\" ] && printf '%s %s\\n' \"$t\" \"$cwd\"
    done
fi
exit 0")

(def activity-rescan-ms (* 5 60000))
(def *activity-scan-at* (atom 0))
(def *activity-roots* (atom {}))  ;; session cwd -> owning checkout (or nil)

(defn activity-cache-path [] (str (config-dir) "/agent-activity.txt"))

(defn kick-agent-activity-scan!
  "Re-read agent session logs in a detached shell (cold logs take seconds),
   writing `ms-seconds cwd` lines to the cache file. At most every 5 minutes."
  []
  (let [now (now-ms)]
    (when (> (- now @*activity-scan-at*) activity-rescan-ms)
      (reset! *activity-scan-at* now)
      (try (ec.io.fs/mkdir-p (config-dir)) (catch _ nil))
      (try (ec.sys/cmd "sh" ["-c" (str "{ ( " agent-activity-script " ) > \"$1.tmp\" 2>/dev/null </dev/null && mv \"$1.tmp\" \"$1\"; } >/dev/null 2>&1 </dev/null &")
                             "loom-activity" (activity-cache-path)])
           (catch _ nil)))))

(defn agent-session-activity
  "[[checkout ms] ...] from the last finished log scan: one pair per agent
   session of the last 90 days."
  []
  (let [out (try (str (or (ec.io.fs/read (activity-cache-path)) "")) (catch _ ""))]
    (vec (keep (fn [line]
                 (let [l (trim (str line))
                       sp (index-of l " ")]
                   (when (and sp (> sp 0))
                     (let [secs (parse-int-safe (subs l 0 sp) nil)
                           cwd (trim (subs l (+ sp 1) (count l)))
                           root (if (contains? @*activity-roots* cwd)
                                  (get @*activity-roots* cwd)
                                  (let [r (git-root-of cwd)] (swap! *activity-roots* assoc cwd r) r))]
                       (when (and secs root) [root (* 1000 secs)])))))
               (String/split out "\n")))))

(defn load-agent-activity! []
  (let [a (agent-session-activity)]
    (reset! *activity-visits* (wm/activity-visits a))
    (kick-agent-activity-scan!)
    a))

(defn project-visits-all [] (wm/merge-visits @*project-visits* @*activity-visits*))

(defn rank-projects [st projs]
  (let [open-cwds (set (keep (fn [t] (when-let [p (first (:panes t))] (:cwd p))) (or (:tabs st) [])))
        visits (project-visits-all)
        now (now-ms)]
    (mapv #(assoc % :dormant? (wm/dormant? % visits open-cwds now))
          (wm/rank-projects (vec projs) visits open-cwds now))))

(defn discover-projects []
  (let [h (home-dir)
        roots [[(str h "/code") "code"] [(str h "/projects") "projects"]]
        budget (atom scan-dir-budget)
        discovered (try (reduce (fn [acc [r cat]] (into acc (scan-git-repos r cat scan-max-depth budget))) [] roots)
                        (finally (ec.atom/dispose! budget)))
        activity (load-agent-activity!)
        used-roots (distinct (concat (map first activity)
                                     (keep #(git-root-of %) (keys @*project-visits*))))
        known (set (map :path discovered))
        used (vec (keep (fn [p]
                          (when (and (not (contains? known p)) (try (ec.io.fs/dir? p) (catch _ false)))
                            (project-entry p (path-basename (parent-dir p)))))
                        used-roots))]
    (into discovered used)))

(defn install-projects! [discovered]
  (let [custom (mapv (fn [[_ spec]]
                       (let [p (expand-tilde (str (or (:path spec) "")))
                             nm (str (or (:name spec) (path-basename p)))
                             cat (str (or (:category spec) "custom"))
                             br (fast-git-branch p)]
                         {:name nm :category cat :label (str cat "/" nm) :path p :branch br :dirty false :custom? true}))
                     @*custom-projects*)
        by-path (reduce (fn [m it] (assoc m (:path it) it)) {} (concat discovered custom))
        st @*state*
        all-projs (rank-projects st (vals by-path))]
    (reset! *state* (assoc-in (assoc-in st [:work :projects] all-projs)
                              [:work :projects-loaded?] true))
    (count all-projs)))

(defn refresh-projects! []
  (install-projects! (discover-projects)))

;; Run the cold directory walk and activity lookup outside the input loop.
;; Only the daemon knows the current custom projects, visits and open panes.
(def *project-scan* (atom nil))

(defn start-project-scan! []
  (when (and (not (get-in @*state* [:work :projects-loaded?])) (nil? @*project-scan*))
    (let [path (str (config-dir) "/projects-" @*boot-id* ".json")]
      (ec.io.fs/mkdir-p (config-dir))
      (ec.sys/cmd "sh" ["-c" "umask 077; ( \"$1\" scan-projects >\"$2.tmp\" || : >\"$2.tmp\"; mv \"$2.tmp\" \"$2\" ) </dev/null >/dev/null 2>&1 &"
                        "loom-scan" (env-or "LOOM_MUX_BIN" "loom-mux") path])
      (reset! *project-scan* {:path path :until (+ (now-ms) 60000)}))))

(defn finish-project-scan! []
  (when-let [scan @*project-scan*]
    (let [p (:path scan)
          ready? (ec.io.fs/file? p)]
      (when (or ready? (> (now-ms) (:until scan)))
        (reset! *project-scan* nil)
        (try
          ;; An explicit refresh during discovery wins.
          (when (and ready? (not (get-in @*state* [:work :projects-loaded?])))
            (let [result (ec.data.codec.json/decode (ec.io.fs/read p))
                  projects (get result "projects")]
              (when (vector? projects)
                (reset! *activity-visits* (get result "activity" {}))
                (reset! *activity-scan-at* (now-ms))
                (install-projects! (mapv #(into {} (map (fn [[k v]] [(keyword k) v]) %)) projects)))))
          (catch _ nil)
          (finally (when ready? (ec.io.fs/rm p))))
        (when (= :new-agent (get-in @*state* [:overlay :kind]))
          (compose-and-send-frame! true))
        (when (get-in @*state* [:work :projects-loaded?])
          (propose-inbox-threads!))))))

(defn rerank-projects!
  "Re-sort the loaded projects by frecency without rescanning the disk."
  []
  (let [activity (load-agent-activity!)
        st @*state*
        projs (get-in st [:work :projects] [])
        known (set (map :path projs))]
    (if (some #(not (contains? known (first %))) activity)
      (refresh-projects!)  ;; the log scan found a checkout outside the scanned roots
      (reset! *state* (assoc-in st [:work :projects] (rank-projects st projs))))))

(defn record-project-visit!
  "Count a visit to the project that owns `dir` (spawning or entering a session there)."
  [dir]
  (let [d (str (or dir ""))
        projs (get-in @*state* [:work :projects] [])
        owner (first (sort-by #(- (count (str (:path %))))
                              (filter #(let [pp (str (:path %))]
                                         (and (> (count pp) 0) (or (= d pp) (starts-with? d (str pp "/")))))
                                      projs)))
        k (if owner (str (:path owner)) d)]
    (when (> (count k) 0)
      (swap! *project-visits* wm/record-visit k (now-ms))
      (save-triage-state!))))

(defn new-agent-path-query?
  "A query typed into the new-agent picker is a folder path only when it starts
  like one (/, ~ or .); anything else filters the project list."
  [q]
  (let [t (trim (str (or q "")))]
    (or (starts-with? t "/") (starts-with? t "~") (starts-with? t "."))))

(declare new-agent-project-matches)

(defn new-agent-str-cmp
  "Character-by-character string order (the runtime's whole-string compare
  misorders strings like alpha / alpine)."
  [a b]
  (loop [i 0]
    (cond (and (>= i (count a)) (>= i (count b))) 0
          (>= i (count a)) -1
          (>= i (count b)) 1
          :else (let [c (compare (subs a i (+ i 1)) (subs b i (+ i 1)))]
                  (if (= c 0) (recur (+ i 1)) c)))))

(defn new-agent-folder-completions
  "Folders that complete a typed path: the children of everything up to the
  last / whose names start with what follows it. Hidden folders only when the
  typed name starts with a dot."
  [q]
  (let [t (trim (str (or q "")))
        slash (loop [i (- (count t) 1)] (cond (< i 0) -1 (= (subs t i (+ i 1)) "/") i :else (recur (- i 1))))
        typed-parent (if (>= slash 0) (subs t 0 (+ slash 1)) "")
        prefix (if (>= slash 0) (subs t (+ slash 1) (count t)) t)
        abs-parent (expand-tilde (if (= typed-parent "") "." typed-parent))
        abs-parent (if (= typed-parent "~/") (str (home-dir) "/") abs-parent)
        lp (lower-str prefix)
        names (try (ec.io.fs/ls abs-parent) (catch _ []))]
    (vec (keep (fn [nm]
                 (let [n (str nm)
                       full (str (if (ends-with? abs-parent "/") abs-parent (str abs-parent "/")) n)]
                   (when (and (starts-with? (lower-str n) lp)
                              (or (starts-with? prefix ".") (not (starts-with? n ".")))
                              (try (ec.io.fs/dir? full) (catch _ false)))
                     {:name n :path full :disp (str typed-parent n) :branch (fast-git-branch full)})))
               (sort (fn [a b] (new-agent-str-cmp (lower-str a) (lower-str b))) (map str names))))))

(defn new-agent-common-prefix [xs]
  (if (empty? xs)
    ""
    (reduce (fn [a b]
              (loop [i 0]
                (if (and (< i (count a)) (< i (count b)) (= (subs a i (+ i 1)) (subs b i (+ i 1))))
                  (recur (+ i 1))
                  (subs a 0 i))))
            (first xs) (rest xs))))

(defn new-agent-matches
  "Candidates for the new-agent picker. A typed path lists the folders that
  complete it (or the Tab cycle being browsed). Otherwise the folder the picker
  was opened from (or the project that owns it) comes first, then the ranked
  projects."
  [st ov q]
  (cond
    (some? (:cycle ov)) (:items (:cycle ov))
    (new-agent-path-query? q) (new-agent-folder-completions q)
    :else (new-agent-project-matches st ov q)))

(defn new-agent-project-matches
  [st ov q]
  (let [projs (or (get-in st [:work :projects]) [])
        here (str (or (:here-cwd ov) ""))
        owner (when (> (count here) 0)
                (first (sort-by #(- (count (str (:path %))))
                                (filter #(let [pp (str (:path %))]
                                           (and (> (count pp) 0) (or (= here pp) (starts-with? here (str pp "/")))))
                                        projs))))
        here-entry (cond
                     (some? owner) (assoc owner :here true)
                     (> (count here) 0) {:name (path-basename here) :path here :branch (fast-git-branch here) :here true}
                     :else nil)
        rest-projs (filter #(not= (:path %) (:path here-entry)) projs)
        all (if here-entry (into [here-entry] rest-projs) (vec rest-projs))
        t (trim (str (or q "")))]
    (vec (filter #(if (= (count t) 0)
                    (or (:here %) (not (:dormant? %)))
                    (contains-ci? (str (:name %) " " (:path %)) t))
                 all))))

(defn new-agent-typed-path
  "Folder for a typed query with no project picked: a path as typed, or a bare
  name as a new folder next to where the picker was opened."
  [ov q]
  (let [t (trim (str (or q "")))]
    (if (new-agent-path-query? t)
      t
      (str (or (:here-cwd ov) (focused-cwd)) "/" t))))

(defn new-agent-default-sel
  "Typing a name selects the best project match; typing a path selects nothing."
  [ov q]
  (if (and (new-agent-path-query? q) (not (:thread-id ov))) -1 0))

(defn new-agent-tab
  "Tab / Shift+Tab in the new-agent picker. Over projects it steps the
  selection. Over a typed path it completes like a shell: the common prefix
  first, then each candidate folder in turn (written into the field so typing
  goes on from there)."
  [st ov dir]
  (let [buf (str (or (:buf ov) ""))
        step (fn [i n] (mod (+ i dir n) n))]
    (cond
      (some? (:cycle ov))
      (let [items (:items (:cycle ov))
            i (step (:idx (:cycle ov)) (count items))]
        (-> ov (assoc :cycle {:items items :idx i}) (assoc :sel i) (assoc :buf (str (:disp (nth items i)) "/"))))

      (new-agent-path-query? buf)
      (let [items (new-agent-folder-completions buf)
            n (count items)
            slash (loop [i (- (count buf) 1)] (cond (< i 0) -1 (= (subs buf i (+ i 1)) "/") i :else (recur (- i 1))))
            typed-name (subs buf (+ slash 1) (count buf))
            lcp (new-agent-common-prefix (map :name items))]
        (cond
          (= n 0) ov
          (= n 1) (-> ov (assoc :buf (str (:disp (first items)) "/")) (assoc :sel -1))
          (> (count lcp) (count typed-name)) (-> ov (assoc :buf (str (subs buf 0 (+ slash 1)) lcp)) (assoc :sel -1))
          :else (let [i (if (> dir 0) 0 (- n 1))]
                  (-> ov (assoc :cycle {:items items :idx i}) (assoc :sel i) (assoc :buf (str (:disp (nth items i)) "/"))))))

      :else
      (let [n (count (new-agent-matches st ov buf))]
        (if (= n 0) ov (assoc ov :sel (step (max -1 (or (:sel ov) 0)) n)))))))

(defn new-agent-overlay
  "Fresh new-agent picker state: empty filter, current project preselected."
  [extra]
  (try (start-project-scan!) (catch _ nil))
  (let [cwd (or (:here-cwd extra) (focused-cwd))
        here (if (get-in @*state* [:work :projects-loaded?]) cwd (or (git-root-of cwd) cwd))]
    (assoc (merge {:kind :new-agent :buf "" :harness-idx 0 :yolo false :sel 0} extra)
           :here-cwd here)))

(defn triage-items [st]
  (let [rank (fn [s] (cond (= s "blocked") 0 (= s "stuck") 1 (= s "done") 2 (= s "working") 3 :else 4))
        items (reduce
                (fn [acc t]
                  (if (= (:kind t) :work)
                    acc
                    (reduce
                      (fn [a p]
                        (conj a {:tab-id (:id t)
                                 :tab-name (:name t)
                                 ;; Tab ids count up ("t12"), and survive restarts: creation order.
                                 :created-seq (parse-int-safe (subs (str (:id t)) 1) 0)
                                 :pane-id (:id p)
                                 :vt-id (:vt-id p)
                                 :pty-id (:pty-id p)
                                 :harness (:harness p)
                                 :yolo (boolean (:yolo p))
                                 :project (or (:project p) (:project t) "")
                                 :state (:state p)
                                 :fg-proc (or (:fg-proc p) "")
                                 :fg-cmd (or (:fg-cmd p) "")
                                 :last-activity (or (:last-activity p) 0)
                                 :unread (boolean (:unread t))
                                 :frozen? (boolean (:frozen? p))
                                 :rank (rank (:state p))
                                 :station-thread (str (or (:station-thread t) ""))
                                 :anim (:anim t)
                                 :cwd (:cwd p) :summary (or (:summary t) "") :chips (or (:chips t) []) :watchdog-reason (or (:watchdog-reason t) "") :bucket (let [tb (get @*triage-buckets* (:id t))] (if (map? tb) (str (or (get tb "bucket") "active")) "active")) :park-note (let [tb (get @*triage-buckets* (:id t))] (if (map? tb) (str (or (get tb "note") "")) ""))}))
                      acc
                      (:panes t))))
                []
                (:tabs st))]
    (vec (sort-by :rank items))))

;; ── Chrome Rendering (Top Tab Bar + Split Borders + Work Tab + Overlays) ────

(defn tab-state-summary [tab]
  (if (= (:kind tab) :work)
    "work"
    (let [states (map :state (:panes tab))]
      (cond
        (some #(= % "blocked") states) "blocked"
        (some #(= % "stuck") states)   "stuck"
        (some #(= % "working") states) "working"
        (some #(= % "done") states)    "done"
        :else "idle"))))

(defn state-glyph [pal state-str unread?]
  (cond
    (= state-str "work")    (str (ansi-fg (:accent pal)) "◈ ")
    (= state-str "blocked") (str (ansi-fg (:blocked pal)) "⚡ ")
    (= state-str "stuck")   (str (ansi-fg (:unread pal)) "⚠ ")
    (= state-str "working") (str (ansi-fg (:working pal)) "◉ ")
    (= state-str "done")    (str (ansi-fg (:done pal)) "✓ ")
    unread?                 (str (ansi-fg (:unread pal)) "● ")
    :else                   (str (ansi-fg (:dim pal)) "○ ")))


(defn any-anim-active? [st]
  (some (fn [t] (some? (:anim t))) (:tabs st)))

(defn expire-finished-anims! []
  (let [st @*state*
        now (now-ms)
        tabs2 (mapv (fn [t]
                      (let [a (:anim t)]
                        (if (nil? a)
                          t
                          (let [elapsed (- now (or (:start a) now))
                                done? (if (= (:phase a) :thinking)
                                        (> elapsed 6500)
                                        (>= elapsed (or (:dur a) 480)))]
                            (if done?
                              (assoc t :anim nil)
                              t)))))
                    (:tabs st))]
    (let [changed? (not= tabs2 (:tabs st))]
      (when changed? (reset! *state* (assoc st :tabs tabs2)))
      changed?)))

;; One bar, the same on every tab: no tab pills to reflow or animate. Sessions
;; are reached from Triage (Alt+a) and Alt+b (buffers).
(defn render-top-bar [st]
  (let [pal (theme-palette (:theme st))
        cols (:cols st)
        tab (active-tab-obj st)
        work? (= (:kind tab) :work)
        pf (:project-filter st)
        ctx (cond
              work? (str "Work · " (if (= (get-in st [:work :focus]) :stage) "Live stage" "Rail"))
              tab (str (:name tab) "  " (tab-state-summary tab))
              :else "")
        brand (str " ◆ loom" (if pf (str "·" pf) "") " ")
        msg (cond
              (and (:status-msg st) (> (count (:status-msg st)) 0)) (:status-msg st)
              (some? @*update-available*) "⬆ New loom: Ctrl+g u"
              :else "")
        right (cond
                (:prefix-mode st) " PREFIX: b buf │ h Prism │ r run-cells │ : repl │ P palette │ c new │ | vsplit │ d detach "
                work? " Alt+b Buffers  Alt+x Commands "
                :else " Alt+a Triage  Alt+b Buffers  Alt+x Commands ")
        right (if (> (+ (count brand) (count right) 8) cols) "" right)
        mid-w (max 0 (- cols (count brand) (count right)))
        mid (pad-or-trunc (str " " ctx (if (> (count msg) 0) (str "  ·  " msg) "")) mid-w)
        rstart (+ (count brand) mid-w 1)]
    (reset! *state* (assoc @*state* :tab-hits
                           (if (and (> (count right) 0) (not (:prefix-mode st)))
                             [{:id "__buffers__" :start-col rstart :end-col cols}]
                             [])))
    (str "\u001b[1;1H"
         (ansi-bg (:brand-bg pal)) (ansi-fg (:brand-fg pal)) ansi-bold brand ansi-reset
         (ansi-bg (:bar-bg pal)) (ansi-fg (:text pal)) mid
         (if (:prefix-mode st)
           (str (ansi-bg (:prefix-bg pal)) (ansi-fg (:prefix-fg pal)) ansi-bold right)
           (str (ansi-bg (:bar-bg pal)) (ansi-fg (:bar-fg pal)) right))
         ansi-reset)))

(defn render-split-borders [st tab]
  (let [panes (:panes tab)
        n (count panes)]
    (if (or (= (:kind tab) :work) (<= n 1))
      ""
      (let [pal (theme-palette (:theme st))
            layout (or (:layout tab) :vsplit)
            fg (ansi-fg (:border pal))
            bg (ansi-bg (:bar-bg pal))]
        (loop [i 0 acc ""]
          (if (>= i (- n 1))
            (str acc ansi-reset)
            (let [r (:rect (nth panes i))]
              (if (= layout :hsplit)
                (let [div-row (+ (:top r) (:rows r))
                      line (str "\u001b[" div-row ";1H" bg fg (repeat-str "─" (:cols st)))]
                  (recur (+ i 1) (str acc line)))
                (let [div-col (+ (:left r) (:cols r))
                      col-str (loop [row 2 s ""]
                                (if (> row (:rows st))
                                  s
                                  (recur (+ row 1) (str s "\u001b[" row ";" div-col "H" bg fg "│"))))]
                  (recur (+ i 1) (str acc col-str)))))))))))

;; ── Native In-Process Work Tab Workbench (Live Stage + Rail) ─────────────────

(defn format-age-short [ts-ms now]
  (wm/age-short ts-ms now))

(defn triage-group-key [item]
  (let [b (str (or (:bucket item) "active"))
        s (str (or (:state item) "idle"))]
    (cond
      (= b "archived") :archived
      (= b "parked") :parked
      (or (= s "blocked") (= s "stuck")) :needs-you
      (= s "working") :active
      :else :done)))

(defn triage-group-rank [gk]
  (cond
    (= gk :needs-you) 0
    (= gk :active) 1
    (= gk :done) 2
    (= gk :parked) 3
    :else 4))

(defn notification-triage-items []
  (mapv (fn [n]
          {:notif? true
           :notif n
           :id (:id n)
           :tab-id (:id n)
           :pane-id (:id n)
           :tab-name (str "🤝 " (:title n))
           :project (str "@" (:from n))
           :harness (if (= (:kind n) "peer-invite") "invite" "grant")
           :state "blocked"
           :bucket "active"
           :summary (:summary n)
           :last-activity (or (:created_at n) (now-ms))
           :unread true})
        (pending-notifications)))

(defn work-triage-partition
  "Triage rail contents for the current mode (see work_model.ec triage-layout).
   A filter searches every session, parked ones included."
  [st]
  (let [wk (:work st)
        flt (or (:filter wk) "")
        mode (if (> (count flt) 0) :status @*triage-mode*)
        all-raw (into (notification-triage-items) (triage-items st))
        matched (vec (filter #(or (= (count flt) 0)
                                  (contains-ci? (str (:tab-name %) " " (:project %) " " (:harness %) " " (:state %) " " (:summary %) " " (:park-note %)) flt))
                             all-raw))
        lay (wm/triage-layout matched mode @*triage-order*)
        lay (if (> (count flt) 0)
              (let [pk (wm/triage-layout matched :parked)]
                {:items (into (:items lay) (:items pk))
                 :groups (into (:groups lay) (map #(update % :start + (count (:items lay))) (:groups pk)))
                 :parked-count 0})
              lay)]
    {:visible (:items lay)
     :groups (:groups lay)
     :mode mode
     :parked-count (:parked-count lay)
     :all (vec (filter #(not= (wm/session-status %) :archived) all-raw))}))

(defn work-view-items [st]
  (let [wk (:work st)
        view (:view wk)
        flt (or (:filter wk) "")]
    (cond
      (= view :triage) (:visible (work-triage-partition st))
      (= view :inbox)
      (:items (inbox-board st))
      (= view :projects)
      (vec (filter #(if (= (count flt) 0)
                      (not (:dormant? %))
                      (contains-ci? (str (:name %) " " (:branch %) " " (:path %)) flt))
                   (:projects wk)))
      :else [])))

;; Grouping ~100 Station messages into threads takes ~12 ms, and every Work
;; frame needs the result (the Inbox count, the board). The threads are a pure
;; function of the inputs below, which change when the inbox refreshes or a
;; thread is read/claimed/assigned, not per frame; frames reuse them and only
;; attach the live sessions, which is cheap.
(def *inbox-memo* (atom nil))

(defn inbox-thread-items
  "Station messages as threads, with project assignment and linked sessions."
  [st]
  (let [msgs (get-in st [:work :messages] [])
        me (let [v (str (or (get-in st [:work :inbox-viewer]) ""))]
             (if (> (count v) 0) v (current-user-name)))
        handled (or (get-in st [:work :handled-threads]) #{})
        k [msgs @*archived-inbox* @*read-threads* @*claimed-threads* @*thread-assign* @*snoozed-threads* me handled]
        memo @*inbox-memo*
        threads (if (and memo (= (:key memo) k))
                  (:val memo)
                  (let [v (wm/inbox-threads msgs
                                            {:archived-ids (set (keys @*archived-inbox*))
                                             :read-ids (set (keys @*read-threads*))
                                             :claimed-ids (set (keys @*claimed-threads*))
                                             :pending-notif-msg-ids #{}
                                             :include-archived? false}
                                            @*thread-assign*
                                            []
                                            {:me me :handled-ids handled :snoozed @*snoozed-threads*})]
                    (reset! *inbox-memo* {:key k :val v})
                    v))
        by-thread (group-by #(str (or (:station-thread %) "")) (triage-items st))]
    (mapv (fn [th] (assoc th :sessions (vec (get by-thread (str (:id th)) [])))) threads)))

(defn inbox-board
  "The inbox as lanes (your move, running, waiting on them), filtered by the
   rail filter; quiet, snoozed and handled threads fold unless expanded (z)."
  [st]
  (let [flt (or (get-in st [:work :filter]) "")
        ths (filter #(or (= (count flt) 0)
                         (contains-ci? (str (:title %) " " (:topic %) " " (:who %) " " (:project %) " " (:ask %)) flt))
                    (inbox-thread-items st))]
    (wm/inbox-board ths (now-ms) (boolean (get-in st [:work :inbox-folded-open?])))))

(def narrow-cols 100) ;; below this the Work tab shows one session at a time

(defn work-narrow? [st]
  (and (< (or (:cols st) 200) narrow-cols) (= (get-in st [:work :view]) :triage)))

(defn work-layout-metrics [st]
  (let [rows (:rows st)
        cols (:cols st)
        wk (:work st)
        view (:view wk)
        ;; A stage client (the desktop's session window) never shows the rail:
        ;; the desktop draws it natively beside the window.
        stage-client? (and (boolean (:client-stage? st)) (= view :triage))
        narrow? (and (not stage-client?) (work-narrow? st))
        ;; Narrow: the sidebar fills the screen until a session is opened,
        ;; then the session does. The stage is always sized full width.
        rail-only? (and narrow? (not= (:focus wk) :stage))
        collapsed? (or narrow? stage-client?
                       (and (= view :triage) (boolean (:rail-collapsed? wk)))
                       (and (= view :inbox) (boolean (:inbox-triage? wk))))
        raw-left (or (:rail-width wk) (max 24 (min 42 (quot (* cols 34) 100))))
        max-left (max 16 (- cols 26))
        left-w (cond rail-only? (- cols 1) collapsed? 0 :else (max 16 (min max-left raw-left)))
        divider-col (if collapsed? 0 (+ left-w 1))
        right-col (if collapsed? 1 (+ left-w 2))
        right-w (max 16 (+ (- cols right-col) 1))
        body-top 4
        body-rows (max 1 (- rows 4))
        compact-hdr? (< rows 13)
        hdr-rows (if compact-hdr? 2 3)
        stage-top (+ body-top hdr-rows)
        stage-rows (max 1 (- rows stage-top))
        stage-rect {:top stage-top :left right-col :rows stage-rows :cols right-w}]
    {:rows rows :cols cols :collapsed? (and collapsed? (not rail-only?)) :narrow? narrow? :rail-only? rail-only?
     :left-w left-w :divider-col divider-col
     :right-col right-col :right-w right-w
     :body-top body-top :body-rows body-rows
     :compact-hdr? compact-hdr? :hdr-rows hdr-rows
     :stage-top stage-top :stage-rows stage-rows :stage-cols right-w
     :stage-rect stage-rect}))

;; The rail cursor is an index, but what the user picked is a row: a session
;; that turns from IDLE to RUNNING moves to another group, and the cursor must
;; move with it. `:sel-key` names the row under the cursor and `:sel-key-at` the
;; index it had when last anchored; an index that still equals `:sel-key-at` was
;; not moved by the user, so the cursor follows the key to its new position.

(defn work-item-key [view it]
  (when it
    (str (name view) ":"
         (cond
           (:notif? it) (str "notif:" (:id it))
           (some? (:pane-id it)) (str "pane:" (:pane-id it))
           (some? (:id it)) (str "id:" (:id it))
           :else (str "path:" (:path it))))))

(defn anchored-work-selection
  "The cursor index for `items`, plus the key to anchor it with."
  [wk items]
  (let [n (count items)]
    (when (> n 0)
      (let [view (:view wk)
            raw (or (:sel wk) 0)
            k (:sel-key wk)
            followed (when (and k (= raw (:sel-key-at wk)))
                       (first (keep-indexed (fn [i it] (when (= (work-item-key view it) k) i)) items)))
            idx (or followed (min (max 0 raw) (- n 1)))]
        {:idx idx :key (work-item-key view (nth items idx))}))))

(defn sync-work-selection!
  "Re-anchor the rail cursor on the row it was on before the list changed."
  []
  (let [st @*state*
        wk (:work st)]
    (when (and wk (not (and (= (:focus wk) :stage) (:stage-pane-id wk))))
      (when-let [a (anchored-work-selection wk (work-view-items st))]
        (when (or (not= (:idx a) (:sel wk)) (not= (:key a) (:sel-key wk)) (not= (:idx a) (:sel-key-at wk)))
          (reset! *state* (assoc st :work (assoc wk :sel (:idx a) :sel-key (:key a) :sel-key-at (:idx a)))))))))

(defn work-selection-index [wk items]
  (when (seq items)
    (if (and (= (:focus wk) :stage) (:stage-pane-id wk))
      (first (keep-indexed (fn [i item] (when (= (:pane-id item) (:stage-pane-id wk)) i)) items))
      (min (max 0 (or (:sel wk) 0)) (- (count items) 1)))))

(defn work-staged-entry [st]
  (let [wk (:work st)]
    (when (= (:view wk) :triage)
      (let [items (work-view-items st)
            n (count items)]
        (when-let [sel (work-selection-index wk items)]
          (let [cur (nth items sel)
                hit (find-pane-by-ref st (:pane-id cur))]
            (when hit
              {:item cur :pane (:pane hit) :tab (:tab hit) :sel sel :count n})))))))

(defn resize-stage-pane-now! [pane-id s-rows s-cols]
  (let [st @*state*
        hit (find-pane-by-ref st pane-id)]
    (when hit
      (let [p (:pane hit)
            prev (:rect p)
            r (max 1 s-rows)
            c (max 1 s-cols)]
        (when (or (nil? prev) (not= (:rows prev) r) (not= (:cols prev) c))
          (ec.pty/resize (:pty-id p) r c)
          (ec.vt/resize (:vt-id p) r c)
          (let [new-rect (assoc (or prev {:top 7 :left 1}) :rows r :cols c)
                tabs2 (vec (map (fn [t]
                                  (if (= (:id t) (:id (:tab hit)))
                                    (assoc t :panes (vec (map #(if (= (:id %) pane-id) (assoc % :rect new-rect) %) (:panes t))))
                                    t))
                                (:tabs @*state*)))]
            (reset! *state* (-> @*state*
                                (assoc :tabs tabs2)
                                (assoc-in [:work :pending-resize] nil)))))))))

(defn schedule-stage-resize! [pane-id s-rows s-cols delay-ms]
  (let [st @*state*
        hit (find-pane-by-ref st pane-id)]
    (when hit
      (let [prev (:rect (:pane hit))
            r (max 1 s-rows)
            c (max 1 s-cols)]
        (when (or (nil? prev) (not= (:rows prev) r) (not= (:cols prev) c))
          (if (<= delay-ms 0)
            (resize-stage-pane-now! pane-id r c)
            (reset! *state* (assoc-in st [:work :pending-resize]
                                      {:pane-id pane-id :rows r :cols c :due-ms (+ (now-ms) delay-ms)}))))))))

(defn maybe-flush-stage-resize! []
  (let [st @*state*
        pr (get-in st [:work :pending-resize])
        tab (active-tab-obj st)]
    (when (and (some? pr) (>= (now-ms) (:due-ms pr)))
      (reset! *state* (assoc-in st [:work :pending-resize] nil))
      (when (and tab (= (:kind tab) :work))
        (let [staged (work-staged-entry @*state*)]
          (when (and staged (= (:id (:pane staged)) (:pane-id pr)))
            (let [m (work-layout-metrics @*state*)]
              (resize-stage-pane-now! (:pane-id pr) (:stage-rows m) (:stage-cols m))
              (compose-and-send-frame! true))))))))

(defn focus-work-stage! []
  (let [st @*state*
        staged (work-staged-entry st)]
    (when staged
      (thaw-pane-if-frozen! (:pane staged))
      (try (record-project-visit! (:cwd (:pane staged))) (catch _ nil))
      (let [m (work-layout-metrics st)
            tid (:id (:tab staged))
            pid (:id (:pane staged))]
        (resize-stage-pane-now! pid (:stage-rows m) (:stage-cols m))
        (let [cur-st @*state*
              tabs2 (vec (map #(if (= (:id %) tid) (assoc % :unread false) %) (:tabs cur-st)))]
          (reset! *state* (-> cur-st
                              (assoc :tabs tabs2)
                              (assoc-in [:work :focus] :stage)
                              (assoc-in [:work :stage-pane-id] pid))))
        (compose-and-send-frame! true)))))

(defn focus-work-rail! []
  (let [st @*state*
        wk (:work st)
        sel (when (= (:view wk) :triage) (work-selection-index wk (work-view-items st)))
        was-collapsed? (boolean (:rail-collapsed? wk))]
    (reset! *state* (-> st
                        (assoc-in [:work :focus] :rail)
                        (assoc-in [:work :stage-pane-id] nil)
                        (assoc-in [:work :sel] (or sel (:sel wk) 0))
                        (assoc-in [:work :rail-collapsed?] false)))
    (when was-collapsed?
      (when-let [staged (work-staged-entry @*state*)]
        (let [m (work-layout-metrics @*state*)]
          (resize-stage-pane-now! (:id (:pane staged)) (:stage-rows m) (:stage-cols m)))))
    (compose-and-send-frame! true)))

(defn toggle-work-rail! []
  (let [st @*state*
        wk (:work st)]
    (when (and (= (:view wk) :triage) (not (work-narrow? st)))
      (let [next-coll? (not (boolean (:rail-collapsed? wk)))
            next-focus (if next-coll? :stage (or (:focus wk) :rail))]
        (reset! *state* (-> st
                            (assoc-in [:work :rail-collapsed?] next-coll?)
                            (assoc-in [:work :stage-pane-id] (when (= next-focus :stage)
                                                              (:id (:pane (work-staged-entry st)))))
                            (assoc-in [:work :focus] next-focus)))
        (when-let [staged (work-staged-entry @*state*)]
          (let [m (work-layout-metrics @*state*)]
            (resize-stage-pane-now! (:id (:pane staged)) (:stage-rows m) (:stage-cols m))))
        (compose-and-send-frame! true)))))

(defn adjust-rail-width! [delta-or-nil]
  (let [st @*state*
        m (work-layout-metrics st)
        cols (:cols st)
        max-w (max 18 (- cols 26))
        next-w (if (nil? delta-or-nil)
                 nil
                 (max 18 (min max-w (+ (:left-w m) delta-or-nil))))]
    (reset! *state* (-> st
                        (assoc-in [:work :rail-collapsed?] false)
                        (assoc-in [:work :rail-width] next-w)))
    (when-let [staged (work-staged-entry @*state*)]
      (let [m2 (work-layout-metrics @*state*)]
        (resize-stage-pane-now! (:id (:pane staged)) (:stage-rows m2) (:stage-cols m2))))
    (compose-and-send-frame! true)))

(defn project-badge-for-item [st item]
  (let [pname (str (or (:project item) ""))
        cwd (str (or (:cwd item) ""))
        projs (or (get-in st [:work :projects]) [])
        hit (first (filter #(or (and (> (count pname) 0) (= (:name %) pname))
                                (and (> (count cwd) 0) (= (:path %) cwd)))
                           projs))]
    (when (and hit (> (count (str (or (:branch hit) ""))) 0))
      (str (:branch hit) (if (and (number? (:dirty hit)) (> (:dirty hit) 0)) (str " *" (:dirty hit))
                             (if (true? (:dirty hit)) " *" ""))))))

;; ── Rail motion ──────────────────────────────────────────────────────────────
;; Per rail (:triage, :inbox): where each item's rows sit this frame, when it
;; appeared, and when its state last changed. Each paint advances it one frame
;; (motion.ec does the maths); *motion-due* asks the loop for another paint
;; while anything is still moving, so the rail repaints ~25 fps only then.

(def *rail-motion* (atom {}))
(def *motion-due* (atom false))

(defn- recent [m now ms at-fn]
  (reduce (fn [acc [k v]] (if (< (- now (at-fn v)) ms) (assoc acc k v) acc)) {} (or m {})))

(defn rail-motion-step!
  "Advance rail `ch` one frame toward `vrows` (target order) and `scroll`.
   Returns the rows in their animated order and the animated scroll row."
  [ch vrows scroll body-rows key-fn state-fn]
  (let [now (now-ms)
        m (get @*rail-motion* ch)
        dt (if m (- now (:at m)) 0)
        ;; First sight of this rail since it was last covered (another tab, a
        ;; new client: compose and attach reset *rail-motion*): start still,
        ;; announce nothing.
        ;; An idle Work tab paints nothing for minutes; that is not "away", and
        ;; advance caps the first step after a quiet spell at 64 ms.
        fresh? (nil? m)
        res (mo/layout (mo/blocks-of vrows key-fn) (if fresh? {} (:pos m)) dt :sheet)
        born (reduce (fn [b k] (assoc b k now))
                     (if fresh? {} (recent (:born m) now 900 identity))
                     (if fresh? [] (:born res)))
        states (reduce (fn [acc r]
                         (if (and (= (:kind r) :item-1) (some? (:item r)))
                           (assoc acc (key-fn (:item r)) (state-fn (:item r)))
                           acc))
                       {} vrows)
        flashes (reduce (fn [f [k s]]
                          (let [old (get (:states m) k)]
                            (if (and (not fresh?) (some? old) (some? s) (not= old s))
                              (assoc f k {:at now :state s})
                              f)))
                        (if fresh? {} (recent (:flashes m) now 900 :at))
                        states)
        sc (mo/advance (if fresh? nil (:scroll m)) scroll :snappy dt)]
    (swap! *rail-motion* assoc ch {:at now :pos (:pos res) :scroll sc :born born :states states :flashes flashes})
    (when (or (:moving? res) (not= (:x sc) (double scroll)) (> (count born) 0) (> (count flashes) 0))
      (reset! *motion-due* true))
    {:rows (:rows res) :scroll (mo/scroll-row (:x sc) (count (:rows res)) body-rows)}))

(defn rail-fx
  "Transient effects for item `k` on rail `ch`: {:born ms :flash {:at :state}}."
  [ch k]
  (let [m (get @*rail-motion* ch)]
    {:born (get (:born m) k) :flash (get (:flashes m) k)}))

(defn triage-motion-key [it] (or (:pane-id it) (:tab-id it) (:id it)))

(defn rail-flash-bg
  "Row background `base`, tinted for a moment in the colour of a new state."
  [pal fx base now]
  (if-let [f (:flash fx)]
    (let [s (:state f)
          tint (cond (= s "blocked") (:blocked pal)
                     (= s "stuck") (:unread pal)
                     (= s "working") (:working pal)
                     (= s "done") (:done pal)
                     :else (:muted pal))
          k (mo/pulse (- now (:at f)) 900 0.35)]
      (if (> k 0.0) (mo/blend tint base k) base))
    base))

(defn build-rail-rows
  "Virtual rail rows for grouped two-line items, scrolled so the selected
   item stays visible. opts: {:fold {:kind :label} placed after the items,
   :extra (fn [i item] [rows]) for rows under an item (inbox peek)}."
  [items groups sel body-rows opts]
  (let [two-line? (>= body-rows 10)
        starts (reduce (fn [m g] (assoc m (:start g) g)) {} (or groups []))
        extra (or (:extra opts) (fn [_ _] []))
        vrows (loop [i 0 acc []]
                (if (>= i (count items))
                  (if-let [fold (:fold opts)]
                    (conj (if (> (count acc) 0) (conj acc {:kind :blank}) acc) fold)
                    acc)
                  (let [it (nth items i)
                        g (get starts i)
                        acc1 (if g
                               (conj (if (> (count acc) 0) (conj acc {:kind :blank}) acc)
                                     {:kind :hdr :group (:key g) :label (:label g)})
                               acc)
                        acc2 (conj acc1 {:kind :item-1 :idx i :item it :sel? (= i sel)})
                        acc3 (if two-line?
                               (conj acc2 {:kind :item-2 :idx i :item it :sel? (= i sel)})
                               acc2)]
                    (recur (+ i 1) (into acc3 (map #(assoc % :idx i :item it :sel? (= i sel)) (extra i it)))))))
        ;; Scroll so the selected item and every row under it are inside the viewport
        sel-pos (loop [k 0]
                  (cond
                    (>= k (count vrows)) 0
                    (and (= (:kind (nth vrows k)) :item-1) (= (:idx (nth vrows k)) sel)) k
                    :else (recur (+ k 1))))
        sel-end (loop [k sel-pos]
                  (if (and (< (+ k 1) (count vrows))
                           (= (:idx (nth vrows (+ k 1))) sel)
                           (not= (:kind (nth vrows (+ k 1))) :item-1))
                    (recur (+ k 1))
                    k))
        scroll (cond
                 (<= (count vrows) body-rows) 0
                 (< sel-end body-rows) 0
                 :else (min (max 0 (- sel-end (- body-rows 2)))
                            (max 0 (- (count vrows) body-rows))))
        ;; With :motion, rows and scroll glide toward this frame's target.
        mv (when (:motion opts)
             (rail-motion-step! (:motion opts) vrows scroll body-rows
                                (or (:key opts) identity) (or (:state opts) (fn [_] nil))))
        vrows (if mv (:rows mv) vrows)
        scroll (if mv (:scroll mv) scroll)
        vis (if (> (count vrows) scroll)
              (subvec vrows scroll (min (count vrows) (+ scroll body-rows)))
              [])]
    vis))

(defn triage-row-hint
  "A triage row's second line: why it needs you, its park note, or what runs it."
  [it]
  (let [st-s (str (or (:state it) "idle"))]
    (cond
      (and (or (= st-s "blocked") (= st-s "stuck")) (> (count (str (:summary it))) 0))
      (str (:summary it))
      (and (or (= st-s "blocked") (= st-s "stuck")) (> (count (str (:watchdog-reason it))) 0))
      (str (:watchdog-reason it))
      (= (str (:bucket it)) "parked")
      (str "parked · " (if (> (count (str (:park-note it))) 0) (:park-note it) (:harness it)))
      (and (string? (:group it)) (> (count (str (:summary it))) 0))
      (str (:harness it) " · " (:summary it))
      (string? (:group it))
      (str (:harness it) (if (> (count (str (:station-thread it))) 0) " · ✉ thread" ""))
      :else
      (str (:harness it) (if (> (count (str (:project it))) 0) (str " · " (:project it)) "")))))

(defn build-triage-rail-rows [items groups parked-count show-fold? sel body-rows]
  (build-rail-rows items groups sel body-rows
                   {:fold (when (and (> parked-count 0) show-fold?)
                            {:kind :parked-toggle :label (str "▸ PARKED (" parked-count ")  [P] revisit")})
                    :motion :triage
                    :key triage-motion-key
                    :state (fn [it] (:state (wm/rail-row it)))}))

(defn wrap-single-line [line max-w]
  (let [w (max 8 max-w)
        s (str (or line ""))]
    (if (<= (count s) w)
      [s]
      (loop [rem s acc []]
        (if (<= (count rem) w)
          (conj acc rem)
          (let [chunk (subs rem 0 w)
                sp (loop [k (- (count chunk) 1)]
                     (cond
                       (< k (quot w 3)) -1
                       (= (subs chunk k (+ k 1)) " ") k
                       :else (recur (- k 1))))]
            (if (> sp 0)
              (recur (subs rem (+ sp 1) (count rem)) (conj acc (subs rem 0 sp)))
              (recur (subs rem w (count rem)) (conj acc chunk)))))))))

(defn wrap-text-lines [text max-w]
  (let [raw-lines (String/split (str (or text "")) "\n")]
    (reduce (fn [acc ln]
              (into acc (wrap-single-line ln max-w)))
            []
            raw-lines)))

(defn classify-doc-line [ln]
  (let [t (trim (str ln))]
    (cond
      (= (count t) 0) :body
      (or (starts-with? t "# ") (starts-with? t "## ") (starts-with? t "### ")
          (starts-with? t "* ") (starts-with? t "** ")) :h1
      (starts-with? t ">") :quote
      (or (starts-with? t "```") (starts-with? t "#+begin_") (starts-with? t "#+end_")
          (starts-with? (str ln) "    ")) :code
      (or (starts-with? t "- ") (starts-with? t "• ")) :bullet
      :else :body)))

(defn project-doc-candidates [proj-path]
  (let [base (expand-tilde (str (or proj-path "")))]
    (if (= (count base) 0)
      []
      (vec (filter #(ec.io.fs/exists? %)
                   [(str base "/README.bl.org")
                    (str base "/PLAN.bl.org")
                    (str base "/ROSTER.ec.org")
                    (str base "/README.md")])))))

(defn build-nonlive-right-pane [st view cur-item right-w body-rows scroll]
  (let [wk (:work st)
        w (max 16 (- right-w 2))]
    (cond
      (nil? cur-item)
      [{:text (cond
                (= view :triage) "All clear — no active agent/shell panes yet. Press Alt+n to launch an agent."
                (= view :inbox) "No Station messages loaded. Press R to refresh."
                (= view :projects) "No recent projects. Type / to search all, R to rescan."
                :else "No terminal tabs open. Press Alt+t to open a shell.")
        :style :muted}]

      (= view :inbox)
      (let [th cur-item
            now (now-ms)
            msgs (wm/thread-messages (:messages wk) (:id th))
            sessions (or (:sessions th) [])
            pending (get-in wk [:assigning (:id th)])
            prop (wm/proposal th)
            act (:action prop)
            wrap-as (fn [style prefix txt]
                      (let [pad (repeat-str " " (count prefix))]
                        (vec (map-indexed (fn [i ln] {:text (str (if (= i 0) prefix pad) ln) :style style})
                                          (wrap-text-lines txt (max 8 (- w (count prefix))))))))
            card (cond
                   pending [{:text "✦ Prism is reading the thread…" :style :h1} {:text "" :style :body}]
                   (nil? prop) [{:text "✦ No proposal yet  ·  [a] ask Prism  ·  [A] pick a project" :style :muted}
                                {:text "" :style :body}]
                   :else
                   (vec (concat
                          [{:text (str "✦ PROPOSED  " (String/upcase (get wm/action-label act))
                                       (if (= (:assigned-by th) "copilot") "" "  (yours)"))
                            :style :h1}]
                          (when (> (count (:ask prop)) 0) (wrap-as :body "  Ask     " (:ask prop)))
                          (cond
                            (= act "agent")
                            (into [{:text (str "  Agent   claude in " (if (> (count (:project prop)) 0) (:project prop) "(pick a project with A)"))
                                    :style :body}]
                                  (wrap-as :quote "  ▸ " (if (> (count (:prompt prop)) 0) (:prompt prop) "Read the thread and do what it asks.")))
                            (= act "reply")
                            (wrap-as :quote "  Reply   " (if (> (count (:reply prop)) 0) (:reply prop) "(no draft — r to write one)"))
                            :else [{:text "  Nothing to do: g marks it handled" :style :body}])
                          [{:text (str "  [g] " (cond (= act "agent") "start the agent" (= act "reply") "review & send this reply" :else "mark handled")
                                       (if (= act "reply") "   [r] blank reply" "   [r] reply")
                                       "   [a] ask again   [A] project")
                            :style :hint}
                           {:text "" :style :body}])))
            body-items
            (vec
              (concat
                card
                (when (seq sessions)
                  (into [{:text (str "SESSIONS (" (count sessions) ")  — Enter opens") :style :h1}]
                        (conj (mapv (fn [s] {:text (str "  " (str (or (:state s) "idle")) "  " (:tab-name s)) :style :bullet}) sessions)
                              {:text "" :style :body})))
                (reduce (fn [acc m]
                          (let [a (wm/message-author m (str (or (get-in @*state* [:work :inbox-viewer]) (current-user-name))))]
                            (into (conj acc
                                        {:text (str "── " (if (:mine? a) "you" (:who a)) " · "
                                                    (let [ag (wm/age-short (wm/time-ms (get m "created")) now)]
                                                      (if (> (count ag) 0) (str ag " ago") "?"))
                                                    (if (= (get m "kind") "task") " · task" ""))
                                         :style :h1})
                                  (conj (mapv (fn [ln] {:text ln :style (classify-doc-line ln)})
                                              (wrap-text-lines (str (or (get m "body") "")) w))
                                        {:text "" :style :body}))))
                        []
                        msgs)))
            hdr-n 4
            vp-rows (max 1 (- body-rows hdr-n))
            total (count body-items)
            max-sc (max 0 (- total vp-rows))
            sc (min (max 0 (or scroll 0)) max-sc)
            vis (if (> total 0) (subvec body-items sc (min total (+ sc vp-rows))) [])
            sc-tag (if (> total vp-rows)
                     (str " [" (+ sc 1) "-" (min total (+ sc vp-rows)) "/" total "] ")
                     "")
            sep-str (str (repeat-str "─" (max 4 (- right-w (count sc-tag) 2))) sc-tag)
            lane (get wm/lane-label (:lane th) "")
            pos (when (:inbox-triage? wk)
                  (let [items (work-view-items @*state*)
                        i (first (keep-indexed (fn [i x] (when (= (:id x) (:id th)) i)) items))]
                    (str (+ 1 (or i 0)) "/" (count items) "  ")))]
        (into [{:text (str (or pos "") (if (:ask? th) "⚡ " "") (or (:title th) "(untitled)")) :style :title}
               {:text (str lane "  ·  " (if (= (:who th) "you") "note to self" (:who th))
                           (if (> (count (str (:project th))) 0) (str "  ·  → " (:project th)) "")
                           "  ·  " (:message-count th) " message" (if (= 1 (:message-count th)) "" "s")
                           (let [ag (wm/age-short (:updated-ms th) now)] (if (> (count ag) 0) (str "  ·  " ag " ago") ""))
                           (if (:claimed? th) "  ·  claimed" "")
                           "  ·  " (:topic th))
                :style :meta}
               {:text (str (if prop (str "[g] " (get wm/action-label act) "  ") "")
                           "[r] reply  [e] done  [S] snooze  "
                           (if (seq sessions) "[Enter] open session" "[Enter] session")
                           (if (:inbox-triage? wk) "  [j/k] next  [t] list" "  [t] triage"))
                :style :hint}
               {:text sep-str :style :sep}]
              vis))

      (= view :projects)
      (let [pname (str (or (:name cur-item) ""))
            br (str (or (:branch cur-item) ""))
            dirty (:dirty cur-item)
            dirty-s (cond (and (number? dirty) (> dirty 0)) (str " *" dirty)
                          (true? dirty) " *"
                          :else "")
            act-tabs (vec (filter #(= (:project %) pname) (:tabs st)))
            rel-msgs (vec (take 8 (filter #(contains-ci? (str (get % "topic") " " (get % "title")) pname)
                                          (:messages wk))))
            docs (project-doc-candidates (:path cur-item))
            body-items
            (vec
              (concat
                [{:text (str "ACTIVE SESSIONS (" (count act-tabs) ")") :style :h1}]
                (if (empty? act-tabs)
                  [{:text "  No open sessions — press a/c/x/G/s to launch one." :style :muted}]
                  (mapv (fn [t]
                          (let [ts (tab-state-summary t)
                                g (cond (= ts "blocked") "⚡" (= ts "working") "◉" (= ts "done") "✓" :else "○")]
                            {:text (str "  " g " " (:name t) "  [" ts " · " (count (:panes t)) " pane(s)]")
                             :style :bullet}))
                        act-tabs))
                [{:text "" :style :body}
                 {:text (str "PROJECT DOCS (" (count docs) ")" (if (> (count docs) 0) "  — press [e] to peek" "")) :style :h1}]
                (if (empty? docs)
                  [{:text "  (none found)" :style :muted}]
                  (mapv (fn [d] {:text (str "  • " (path-basename d)) :style :code}) docs))
                [{:text "" :style :body}
                 {:text (str "RELATED MESSAGES (" (count rel-msgs) ")") :style :h1}]
                (if (empty? rel-msgs)
                  [{:text "  (none)" :style :muted}]
                  (reduce (fn [acc m]
                            (into acc (mapv (fn [ln] {:text ln :style :bullet})
                                            (wrap-text-lines (str "• " (or (get m "title") "(untitled)")
                                                                  "  (" (or (get m "sender") "?") ")")
                                                             w))))
                          []
                          rel-msgs))))
            hdr-n 4
            vp-rows (max 1 (- body-rows hdr-n))
            total (count body-items)
            max-sc (max 0 (- total vp-rows))
            sc (min (max 0 (or scroll 0)) max-sc)
            vis (if (> total 0) (subvec body-items sc (min total (+ sc vp-rows))) [])
            sc-tag (if (> total vp-rows)
                     (str " [" (+ sc 1) "-" (min total (+ sc vp-rows)) "/" total "] ")
                     "")
            sep-str (str (repeat-str "─" (max 4 (- right-w (count sc-tag) 2))) sc-tag)]
        (into [{:text (str pname (if (> (count br) 0) (str "  (" br dirty-s ")") "")) :style :title}
               {:text (str "Path: " (:path cur-item)) :style :meta}
               {:text "Spawn: [a] Agy  [c] Claude  [x] Codex  [G] Gemini  [s] Shell  [e] Peek  [g] jump" :style :hint}
               {:text sep-str :style :sep}]
              vis))

      :else
      (let [panes (or (:panes cur-item) [])
            pane-lines (mapv (fn [p]
                               (let [r (:rect p)]
                                 {:text (str "  • " (:id p) "  [" (:harness p) " · " (:state p)
                                             (if r (str " · " (:cols r) "x" (:rows r)) "") "]  " (or (:cwd p) ""))
                                  :style :bullet}))
                             panes)]
        (into [{:text (str (:name cur-item) "  (" (:id cur-item) ")") :style :title}
               {:text (str "Project: " (or (:project cur-item) "-") "  ·  Layout: " (name (or (:layout cur-item) :single))) :style :meta}
               {:text "Keys: [Enter] focus tab  [x] close tab  [n] new shell" :style :hint}
               {:text (repeat-str "─" (max 4 (- right-w 2))) :style :sep}
               {:text (str "PANES (" (count panes) ")") :style :h1}]
              pane-lines)))))

;; ── Inbox rail: two lines per thread, lanes, peek and fold ──────────────────

(defn inbox-peek-rows
  "Rows under a peeked thread: its last two messages, wrapped to the rail."
  [th w]
  (let [ms (take-last 2 (or (:messages th) []))]
    (vec (take 8 (mapcat (fn [m]
                           (map (fn [ln] {:kind :peek :text ln})
                                (wrap-single-line (str (:sender m) ": "
                                                       (join " " (filter #(> (count %) 0)
                                                                         (map trim (String/split (str (:body m)) "\n")))))
                                                  w)))
                         ms)))))

(defn inbox-rail-rows [board sel body-rows left-w peek-ids folded-open?]
  (let [ft (wm/fold-text (:folded board))]
    (build-rail-rows (:items board) (:groups board) sel body-rows
                     {:fold (cond
                              folded-open? {:kind :inbox-fold :label "▾ fold quiet, snoozed and handled  [z]"}
                              (> (count ft) 0) {:kind :inbox-fold :label (str "▸ " ft "  [z]")}
                              :else nil)
                      :motion :inbox
                      :key :id
                      :extra (fn [_ th] (if (contains? peek-ids (:id th))
                                          (inbox-peek-rows th (max 8 (- left-w 7)))
                                          []))})))

(defn person-color [pal who]
  (let [hues [(:accent pal) (:working pal) (:done pal) (:blocked pal) (:unread pal) [167 139 250] [244 114 182]]]
    (nth hues (mod (ec.io.crypto/term-hash (str who)) (count hues)))))

;; Work rows are sized in terminal columns. Keep emoji modifiers, joined
;; sequences, flag pairs and combining accents together at the clipping point.
(def work-wide-cell
  #"[⚡⌚⌛⏩-⏬⏰⏳☔☕♈-♓♿⚓⚪⚫⚽⚾✅✨❌❎⭐⭕🀀-🫿ᄀ-ᅟ⺀-꓏가-힣豈-﫿！-～️]")

(defn fit-work-text [txt width]
  (if (or (<= width 0) (nil? txt)
          (and (not (re-find work-wide-cell txt))
               (not (re-find #"[̀-ͯ︎‍]" txt))))
    (pad-or-trunc txt width)
    (let [clusters (re-seq #"[🇦-🇿]{2}|.[̀-ͯ︎️🏻-🏿]*(?:‍.[̀-ͯ︎️🏻-🏿]*)*" txt)]
      (loop [i 0 used 0 out ""]
        (if (>= i (count clusters))
          (str out (repeat-str " " (- width used)))
          (let [c (nth clusters i)
                end (+ used (if (re-find work-wide-cell c) 2 1))]
            (if (or (> end width) (and (= end width) (< (+ i 1) (count clusters))))
              (str out "…" (repeat-str " " (- width used 1)))
              (recur (+ i 1) end (str out c)))))))))

(defn render-inbox-rail-row
  "ANSI for one inbox rail row at `screen-row`; records click targets in `hits`."
  [vr pal left-w screen-row edge now hits]
  (let [k (:kind vr)
        th (:item vr)
        sel? (:sel? vr)
        bg (if sel? (:sel-bg pal) (:surface pal))
        line (fn [fg txt] (str "\u001b[" screen-row ";1H" (ansi-bg (:surface pal)) (ansi-fg fg)
                               (fit-work-text txt left-w) ansi-reset edge))]
    (when (and th (contains? #{:item-1 :item-2 :peek} k))
      (swap! hits conj {:kind :item :idx (:idx vr) :start-row screen-row :end-row screen-row}))
    (cond
      (or (nil? vr) (= k :blank)) (line (:text pal) "")

      (= k :hdr)
      (let [fg (get {:your-move (:blocked pal) :running (:working pal) :waiting (:muted pal)} (:group vr) (:dim pal))]
        (str "\u001b[" screen-row ";1H" (ansi-bg (:surface pal)) (ansi-fg fg) ansi-bold
             (fit-work-text (str " " (:label vr)) left-w) ansi-reset edge))

      (= k :inbox-fold)
      (do (swap! hits conj {:kind :inbox-fold :start-row screen-row :end-row screen-row})
          (line (:muted pal) (str " " (:label vr))))

      (= k :item-1)
      (let [mark (wm/thread-mark th)
            mark-cells (if (= mark "⚡") mark (str mark " "))
            mfg (cond (= mark "⚡") (:blocked pal)
                      (or (= mark "◉") (= mark "▶")) (:working pal)
                      (= mark "•") (:unread pal)
                      :else (:muted pal))
            who (str (:who th))
            age (wm/age-short (:updated-ms th) now)
            unread? (:unread? th)
            quiet? (contains? #{:quiet :snoozed :done :waiting} (:lane th))
            title-w (max 4 (- left-w 7 (count age)))
            st @*state*
            jump? (= (get-in st [:work :jump :view]) :inbox)
            born (when-not jump? (:born (rail-fx :inbox (:id th))))
            title (fit-work-text (mo/title-text (str (:title th)) title-w nil born now) title-w)
            tfg (cond sel? (:sel-fg pal) quiet? (:muted pal) :else (:text pal))
            jc (when jump?
                 (jump-cell title (jump-hint-for st :inbox th) (get-in st [:work :jump :typed]) pal tfg (or sel? unread?)))]
        (str "\u001b[" screen-row ";1H" (ansi-bg bg)
             (ansi-fg (if sel? (:accent pal) (:surface pal))) (if sel? "▌" " ")
             (if (:badge jc) (jump-badge pal (:badge jc) false) (str (ansi-fg mfg) mark-cells))
             (ansi-fg (person-color pal who)) ansi-bold (fit-work-text (if (= who "you") "me" (wm/initials who)) 2) ansi-reset (ansi-bg bg)
             " "
             (ansi-fg tfg)
             (if (or sel? unread?) ansi-bold "") (if jc (:txt jc) title) ansi-reset (ansi-bg bg)
             " " (ansi-fg (if unread? (:unread pal) (:dim pal))) age
             ansi-reset edge))

      (= k :item-2)
      (let [sub (wm/thread-subline th)
            p (wm/proposal th)
            chip (when (and p (not= (:lane th) :running)) (:chip p))
            w (- left-w 6)
            body (fit-work-text sub w)
            split-at (if chip (min (count chip) (count body)) 0)]
        (str "\u001b[" screen-row ";1H" (ansi-bg bg) (ansi-fg (if sel? (:accent pal) (:surface pal))) (if sel? "▌" " ")
             "     "
             (ansi-fg (:accent pal)) (subs body 0 split-at)
             (ansi-fg (if sel? (:text pal) (:muted pal))) (subs body split-at (count body))
             ansi-reset edge))

      (= k :peek)
      (str "\u001b[" screen-row ";1H" (ansi-bg bg) (ansi-fg (if sel? (:accent pal) (:surface pal))) (if sel? "▌" " ")
           (ansi-fg (:dim pal)) (fit-work-text (str "     " (:text vr)) (- left-w 1)) ansi-reset edge)

      :else (line (:text pal) ""))))

(defn- render-work-rows [st rail-hits]
  (let [pal (theme-palette (:theme st))
        m (work-layout-metrics st)
        now (now-ms)
        rows (:rows m)
        cols (:cols m)
        wk (:work st)
        view (:view wk)
        flt (or (:filter wk) "")
        focus (if (= view :triage) (or (:focus wk) :rail) :rail)
        collapsed? (:collapsed? m)
        left-w (:left-w m)
        right-col (:right-col m)
        right-w (:right-w m)
        body-top (:body-top m)
        body-rows (:body-rows m)
        stage-top (:stage-top m)
        stage-rows (:stage-rows m)
        stage-cols (:stage-cols m)
        stage-rect (:stage-rect m)
        triage-part (work-triage-partition st)
        all-triage (:all triage-part)
        summary (wm/rail-summary all-triage)
        blocked-n (:blocked summary)
        ;; Row 2: Sub-nav pills + live status summary
        triage-lbl (if (> blocked-n 0) (str "1 Triage ⚡" blocked-n) "1 Triage")
        board (when (= view :inbox) (inbox-board st))
        inbox-n (count (filter #(= :your-move (:lane %))
                               (if board (:items board) (:items (wm/inbox-board (inbox-thread-items st) now false)))))
        inbox-lbl (if (> inbox-n 0) (str "2 Inbox " inbox-n) "2 Inbox")
        nav-items [[:triage triage-lbl] [:inbox inbox-lbl] [:projects "3 Projects"]]
        nav-res (loop [i 0 col 2 acc (str "[2;1H" (ansi-bg (:panel-bg pal)) " ") hits []]
                  (if (>= i (count nav-items))
                    {:ansi acc :col col :hits hits}
                    (let [[vid label] (nth nav-items i)
                          act? (= vid view)
                          vis (+ 2 (count label) (if (and (= vid :triage) (> blocked-n 0)) 1 0))
                          pill (str (if act? (str (ansi-bg (:brand-bg pal)) (ansi-fg (:brand-fg pal)) ansi-bold)
                                             (str (ansi-bg (:panel-bg pal)) (ansi-fg (:muted pal))))
                                    " " label " " ansi-reset (ansi-bg (:panel-bg pal)) " ")]
                      (recur (+ i 1) (+ col vis 1) (str acc pill)
                             (conj hits {:view vid :start-col col :end-col (+ col vis -1)})))))
        summary-txt (:text summary)
        flt-hint (cond
                   (:filtering? wk) (str "  /" flt "▏")
                   (> (count flt) 0) (str "  [filter: " flt "]")
                   (= view :triage) (if (= focus :stage)
                                      "  ● IN SESSION  Esc leave · Shift+Esc sends Esc · Alt+z panel"
                                      (let [mode (:mode triage-part)
                                            pill (fn [k lbl] (if (= mode k) (str "[" lbl "]") (str " " lbl " ")))]
                                        (str "  " (pill :project "o by project") (pill :status "s by status")
                                             (pill :parked (str "P parked " (:parked-count triage-part)))
                                             (if (> (count summary-txt) 0) (str "  " summary-txt) ""))))
                   (= view :inbox) (str "  " (if (:inbox-triage? wk) "TRIAGE · one thread at a time · t list" "whose move first · t triage · z folded · / filter"))
                   :else "  j/k nav · / filter · R refresh")
        nav-line (str (:ansi nav-res) (ansi-fg (if (= focus :stage) (:accent pal) (:muted pal)))
                      (fit-work-text flt-hint (max 0 (- cols (- (:col nav-res) 1))))
                      ansi-reset)
        ;; Row 3: Separator
        rail-only? (:rail-only? m)
        sep-line (if (or collapsed? rail-only?)
                   (str "[3;1H" (ansi-bg (:surface pal)) (ansi-fg (:accent pal))
                        (repeat-str "─" cols) ansi-reset)
                   (str "[3;1H" (ansi-bg (:surface pal))
                        (ansi-fg (if (= focus :rail) (:accent pal) (:border pal)))
                        (repeat-str "─" left-w)
                        (ansi-fg (:border pal)) "┬"
                        (ansi-fg (if (= focus :stage) (:accent pal) (:border pal)))
                        (repeat-str "─" right-w) ansi-reset))
        ;; Compute items & selected entry
        items (if (= view :triage) (:visible triage-part) (work-view-items st))
        sel (or (work-selection-index wk items) -1)
        jump-open? (= (get-in wk [:jump :view]) view)
        jump-typed (str (get-in wk [:jump :typed]))
        cur-item (when (>= sel 0) (nth items sel))
        narrow? (:narrow? m)
        staged-hit (when (and (= view :triage) (some? cur-item))
                     (find-pane-by-ref st (:pane-id cur-item)))
        staged-pane (when staged-hit (:pane staged-hit))
        live-stage? (and (= view :triage) (some? staged-pane) (not rail-only?))
        pane-rect (when staged-pane (:rect staged-pane))
        vt-exact? (and live-stage?
                       (some? pane-rect)
                       (= (:cols pane-rect) stage-cols)
                       (= (:rows pane-rect) stage-rows))
        vt-fits? (and live-stage?
                      (some? pane-rect)
                      (<= (:cols pane-rect) stage-cols)
                      (<= (:rows pane-rect) stage-rows))
        _ (when (and live-stage? (not vt-exact?) (nil? (:pending-resize wk)))
            (schedule-stage-resize! (:id staged-pane) stage-rows stage-cols 60))
        ;; Precompute grouped 2-line triage rail rows
        triage-vrows (when (and (= view :triage) (not collapsed?))
                       (build-triage-rail-rows items
                                               (:groups triage-part)
                                               (:parked-count triage-part)
                                               (= (:mode triage-part) :status)
                                               sel
                                               body-rows))
        inbox-vrows (when (and (= view :inbox) (not collapsed?))
                      (inbox-rail-rows board sel body-rows left-w
                                       (or (:inbox-peek wk) #{}) (boolean (:inbox-folded-open? wk))))
        ;; Build right-hand lines for header or non-live views
        right-lines
        (cond
          (nil? cur-item)
          [(cond
             (= view :triage) (if (= @*triage-mode* :parked)
                                "Nothing parked. P goes back to the sessions."
                                "All clear — no sessions yet. Alt+n launches an agent; Enter on an inbox thread starts one.")
             (= view :inbox) "No Station threads. Press R to refresh."
             (= view :projects) "No recent projects. Type / to search all, R to rescan."
             :else "")]

          (:notif? cur-item)
          (let [n (:notif cur-item)
                is-grant? (= (:kind n) "grant-request")
                pr (or (:preset n) "full")
                pr-lbl (cond (= pr "view") "View (read)" (= pr "pair") "Pair (read+write)" :else "Full + REPL (read+write+eval)")
                sc (str (or (:scope n) ""))]
            (if is-grant?
              [{:text (str "🤝 ACCESS REQUEST FROM @" (:from n)) :style :title}
               {:text (str "Pre-filled by Loomux fast harness (" (or (:source n) "fast") ")") :style :meta}
               {:text (repeat-str "─" (max 4 (- right-w 2))) :style :sep}
               {:text (str "Action:  Share Loomux session with @" (:grantee n)) :style :h1}
               {:text (str "Preset:  [" pr-lbl "]   (press Tab to cycle)") :style :bullet}
               {:text (str "Scope:   " (if (> (count sc) 0) sc "All sessions")) :style :bullet}
               {:text "" :style :body}
               {:text "Original Inbox Message:" :style :h1}
               {:text (str "  " (or (:raw_text n) (:summary n))) :style :body}
               {:text "" :style :body}
               {:text (repeat-str "─" (max 4 (- right-w 2))) :style :sep}
               {:text "Keys:  [y / Enter] ✓ Approve & Share via Inbox   [Tab] Cycle preset   [n] Decline" :style :hint}]
              [{:text (str "🔗 PEER SESSION INVITE FROM @" (:from n)) :style :title}
               {:text (str "Scope: " (if (> (count sc) 0) sc "All sessions") " · Caps: " (join ", " (or (:caps n) []))) :style :meta}
               {:text (repeat-str "─" (max 4 (- right-w 2))) :style :sep}
               {:text (str (:summary n)) :style :body}
               {:text "" :style :body}
               {:text "Keys:  [y / Enter] ✓ Accept & Connect   [n] Dismiss" :style :hint}]))

          live-stage?
          (let [st-label (str (or (:state cur-item) "idle"))
                focus-tag (if (= focus :stage) "● LIVE" "○ RAIL")
                git-b (project-badge-for-item st cur-item)
                age (format-age-short (:last-activity cur-item) now)
                st-pill (cond (= st-label "blocked") "⚡ BLOCKED"
                              (= st-label "stuck")   "⚠ STUCK"
                              (= st-label "working") "◉ WORKING"
                              (= st-label "done")    "✓ DONE"
                              :else                  "○ IDLE")
                meta-parts (vec (filter #(> (count %) 0)
                                        [(str (:harness cur-item))
                                         (str (:project cur-item))
                                         (or git-b "")
                                         st-pill
                                         (if (> (count age) 0) (str age " ago") "")]))
                hdr1 (str focus-tag "  " (:tab-name cur-item) "   " (join " · " meta-parts))
                chips (or (:chips cur-item) [])
                chip-hint (if (> (count chips) 0) (str "  · " (first chips)) "")
                hdr2 (cond
                       (or (= st-label "blocked") (= st-label "stuck"))
                       (str "NEEDS YOU: [y] Approve  [n] Reject  [r] Reply  [Enter] Interact" chip-hint)
                       (and narrow? (= focus :stage))
                       "Typing → session  ·  Esc back  ·  Shift+Esc sends Esc"
                       (= focus :stage)
                       "Typing goes to the session  ·  [Esc] back to list  ·  [Shift+Esc] Esc to session  ·  [Alt+z] panel"
                       :else
                       (str "[Enter] open  [g] jump  [+] new here  [r] reply  "
                            (if (= (wm/session-status cur-item) :parked) "[p] unpark" "[p] park")
                            "  [</>] width  [Alt+z] panel"))
                sep (repeat-str "─" right-w)]
            (if (:compact-hdr? m) [hdr1 sep] [hdr1 hdr2 sep]))

          :else
          (build-nonlive-right-pane st view cur-item right-w body-rows (or (:right-scroll wk) 0)))
        dwell-lines (when (and live-stage? (not vt-fits?))
                      (let [vt-txt (ec.vt/format (:vt-id staged-pane) "plain" true)
                            ls (vec (String/split vt-txt "
"))]
                        (if (> (count ls) stage-rows)
                          (subvec ls (- (count ls) stage-rows))
                          ls)))
        ;; Render body rows: one self-positioned string per screen row, so the
        ;; frame sender can resend only the rows that changed.
        ;; Anchor the edge even when a client disagrees on emoji width.
        edge (str "\u001b[" (:divider-col m) "G" (ansi-bg (:surface pal))
                  (ansi-fg (if (= focus :stage) (:accent pal) (:border pal))) "│" ansi-reset)
        body-ansi
        (loop [i 0 acc []]
          (if (>= i body-rows)
            acc
            (let [screen-row (+ body-top i)
                  left-part
                  (cond
                    collapsed? ""

                    (= view :triage)
                    (let [vr (when (and triage-vrows (< i (count triage-vrows))) (nth triage-vrows i))
                          vkind (when vr (:kind vr))]
                      (cond
                        (or (nil? vr) (= vkind :blank))
                        (str "[" screen-row ";1H" (ansi-bg (:surface pal))
                             (repeat-str " " left-w) ansi-reset
                             edge)

                        (= vkind :hdr)
                        (let [hfg (cond (= (:group vr) :needs-you) (:blocked pal)
                                        (= (:group vr) :running) (:working pal)
                                        (string? (:group vr)) (:accent pal)
                                        :else (:muted pal))
                              ;; The project you are under offers +: pressing it opens a new session there.
                              n-tag " + "
                              here? (and (string? (:group vr)) (some? cur-item) (not (:notif? cur-item))
                                         (= (:group cur-item) (:group vr)) (not= focus :stage)
                                         (> left-w (+ (count n-tag) 6)))
                              _ (when here?
                                  (swap! rail-hits conj {:kind :new-in-project :start-row screen-row :end-row screen-row
                                                         :min-col (- left-w (count n-tag))}))]
                          (str "[" screen-row ";1H" (ansi-bg (:surface pal)) (ansi-fg hfg) ansi-bold
                               (if here?
                                 (str (fit-work-text (str " " (:label vr)) (- left-w (count n-tag)))
                                      (ansi-fg (:hint pal)) n-tag)
                                 (fit-work-text (str " " (:label vr)) left-w))
                               ansi-reset
                               edge))

                        (= vkind :parked-toggle)
                        (do (swap! rail-hits conj {:kind :parked-toggle :start-row screen-row :end-row screen-row})
                            (str "[" screen-row ";1H" (ansi-bg (:surface pal)) (ansi-fg (:muted pal))
                                 (fit-work-text (str " " (:label vr)) left-w) ansi-reset
                                 edge))

                        (= vkind :item-1)
                        (let [it (:item vr)
                              sel? (:sel? vr)
                              _ (swap! rail-hits conj {:kind :item :idx (:idx vr) :start-row screen-row :end-row screen-row})
                              st-s (:state (wm/rail-row it))
                              glyph (str (:glyph (wm/rail-row it)) (if (= st-s "blocked") "" " "))
                              gfg (cond (= st-s "parked")  (:muted pal)
                                        (= st-s "blocked") (:blocked pal)
                                        (= st-s "stuck")   (:unread pal)
                                        (= st-s "working") (:working pal)
                                        (= st-s "done")    (:done pal)
                                        :else (:dim pal))
                              age (format-age-short (:last-activity it) now)
                              rt-tag (str (if (:unread it) "•" "") (if (> (count age) 0) (str " " age) ""))
                              rt-len (count rt-tag)
                              name-budget (max 6 (- left-w 4 rt-len))
                              fx (rail-fx :triage (triage-motion-key it))
                              ;; Renames scramble then decode in place; new rows decode in.
                              nm (fit-work-text (if jump-open?
                                                 (str (:tab-name it))
                                                 (mo/title-text (str (:tab-name it)) name-budget (:anim it) (:born fx) now))
                                               name-budget)
                              bg (rail-flash-bg pal fx (if sel? (:sel-bg pal) (:surface pal)) now)
                              fg (if sel? (:sel-fg pal) (:text pal))
                              jc (when jump-open? (jump-cell nm (jump-hint-for st :triage it) jump-typed pal fg sel?))]
                          (str "[" screen-row ";1H"
                               (ansi-bg bg) (ansi-fg (if sel? (:accent pal) gfg))
                               (if sel? "▌" " ")
                               (if (:badge jc) (jump-badge pal (:badge jc) false) (str (ansi-fg gfg) glyph))
                               (ansi-fg fg) (if sel? ansi-bold "") (if jc (:txt jc) nm)
                               (ansi-fg (if (:unread it) (:unread pal) (:muted pal)))
                               (if (> rt-len 0) rt-tag "")
                               (repeat-str " " (max 0 (- left-w (+ 3 name-budget rt-len))))
                               ansi-reset
                               edge))

                        (= vkind :item-2)
                        (let [it (:item vr)
                              sel? (:sel? vr)
                              _ (swap! rail-hits conj {:kind :item :idx (:idx vr) :start-row screen-row :end-row screen-row})
                              st-s (str (or (:state it) "idle"))
                              hint (triage-row-hint it)
                              bg (rail-flash-bg pal (rail-fx :triage (triage-motion-key it))
                                                (if sel? (:sel-bg pal) (:surface pal)) now)
                              sfg (if (or (= st-s "blocked") (= st-s "stuck")) (:blocked pal) (:muted pal))]
                          (str "[" screen-row ";1H"
                               (ansi-bg bg) (ansi-fg (if sel? (:accent pal) sfg))
                               (if sel? "▌" " ")
                               (ansi-fg sfg) (fit-work-text (str "  " hint) (- left-w 1))
                               ansi-reset
                               edge))

                        :else ""))

                    (= view :inbox)
                    (render-inbox-rail-row (when (< i (count inbox-vrows)) (nth inbox-vrows i))
                                           pal left-w screen-row edge now rail-hits)

                    :else
                    (let [item (when (< i (count items)) (nth items i))
                          sel? (and (some? item) (= i sel))
                          _ (when item (swap! rail-hits conj {:kind :item :idx i :start-row screen-row :end-row screen-row}))
                          left-txt (cond
                                     (nil? item) ""
                                     (= view :projects)
                                     (str (:name item) (if (> (count (:branch item)) 0) (str " [" (:branch item) "]") ""))
                                     :else
                                     (str (:id item) " " (:name item) " [" (tab-state-summary item) "]"))
                          row-fg (if sel? (:sel-fg pal) (:text pal))
                          fitted (fit-work-text left-txt (- left-w 1))
                          jc (when (and jump-open? item) (jump-cell fitted (jump-hint-for st view item) jump-typed pal row-fg sel?))]
                      (str "[" screen-row ";1H"
                           (if sel?
                             (str (ansi-bg (:sel-bg pal)) (ansi-fg (:sel-fg pal)) ansi-bold)
                             (str (ansi-bg (:surface pal)) (ansi-fg (:text pal))))
                           (if sel? "▌" " ")
                           (cond
                             (nil? jc) fitted
                             (:badge jc) (str (jump-badge pal (:badge jc) sel?) (ansi-fg row-fg)
                                              (fit-work-text left-txt (- left-w 3)))
                             :else (:txt jc))
                           ansi-reset
                           edge)))
                  in-live-vp? (and live-stage? (>= screen-row stage-top))
                  right-part
                  (cond
                    rail-only? ""
                    (and in-live-vp? vt-fits?)
                    ""
                    in-live-vp?
                    (let [di (- screen-row stage-top)
                          dline (if (and dwell-lines (< di (count dwell-lines))) (nth dwell-lines di) "")]
                      (str "[" screen-row ";" right-col "H"
                           (ansi-bg (:surface pal)) (ansi-fg (:text pal))
                           (fit-work-text dline right-w) ansi-reset))
                    :else
                    (let [raw-r (if (< i (count right-lines)) (nth right-lines i) "")
                          styled? (map? raw-r)
                          rline (if styled? (str (or (:text raw-r) "")) (str raw-r))
                          rstyle (if styled? (:style raw-r) nil)
                          blocked-hdr? (and live-stage? (= i 1) (or (= (:state cur-item) "blocked") (= (:state cur-item) "stuck")))
                          rfg (cond
                                (and live-stage? (= i 0)) (if (= focus :stage) (:accent pal) (:text pal))
                                blocked-hdr? (:blocked pal)
                                (and live-stage? (= i 1)) (:muted pal)
                                (and live-stage? (= i (- (:hdr-rows m) 1))) (:border pal)
                                (= rstyle :title) (:accent pal)
                                (= rstyle :h1) (:accent pal)
                                (= rstyle :meta) (:muted pal)
                                (= rstyle :hint) (:muted pal)
                                (= rstyle :sep) (:border pal)
                                (= rstyle :quote) (:muted pal)
                                (= rstyle :code) (:working pal)
                                (= rstyle :muted) (:muted pal)
                                (= i 0) (:accent pal)
                                :else (:text pal))
                          rbg (cond
                                blocked-hdr? (:panel-bg pal)
                                (and live-stage? (< i (- (:hdr-rows m) 1))) (:panel-bg pal)
                                (or (= rstyle :title) (= rstyle :meta) (= rstyle :hint)) (:panel-bg pal)
                                :else (:surface pal))
                          rbold? (or (and live-stage? (= i 0)) blocked-hdr? (= rstyle :title) (= rstyle :h1))
                          is-sep? (or (and live-stage? (= i (- (:hdr-rows m) 1))) (= rstyle :sep))]
                      (str "\u001b[" screen-row ";" right-col "H"
                           (ansi-bg rbg) (ansi-fg rfg)
                           (if rbold? ansi-bold "")
                           (fit-work-text (if is-sep? rline (str " " rline)) right-w)
                           ansi-reset)))]
              (recur (+ i 1) (conj acc (str left-part right-part))))))
        ;; Footer row
        foot-txt (cond
                   (and narrow? (= focus :stage))
                   " Esc back │ Shift+Esc sends Esc"
                   (and (= view :triage) (= focus :stage))
                   " IN SESSION: typing → agent │ Esc back to list │ Shift+Esc sends Esc │ Alt+z panel │ Wheel scroll"
                   jump-open?
                   (str " JUMP" (if (> (count jump-typed) 0) (str " " jump-typed "…") "")
                        ": type a lit letter │ Backspace undo │ Esc cancel")
                   (= view :triage)
                   " j/k move │ Enter open │ g jump │ + new here │ y/n approve │ r reply │ p park │ o/s/P group │ / filter"
                   (= view :inbox) " INBOX: g jump │ d do proposal │ r reply │ e done │ S snooze │ Space peek │ a propose │ A pick │ Enter session │ z fold"
                   :else " PROJECTS (most used first): g jump │ a agy │ c claude │ x codex │ G gemini │ s shell │ e peek │ J/K scroll")
        footer (str "[" rows ";1H"
                    (ansi-bg (if (= focus :stage) (:brand-bg pal) (:bar-bg pal)))
                    (ansi-fg (if (= focus :stage) (:brand-fg pal) (:bar-fg pal)))
                    (pad-or-trunc foot-txt cols) ansi-reset)]
    (reset! *state* (-> @*state*
                        (assoc-in [:work :subnav-hits] (:hits nav-res))
                        (assoc-in [:work :rail-hits] @rail-hits)
                        (assoc-in [:work :stage-rect] (when live-stage? stage-rect))))
    (let [row-strs (into [nav-line sep-line] (conj body-ansi footer))]
      {:chrome (apply str row-strs)
       :rows row-strs
       :live-stage? live-stage?
       :vt-fits? vt-fits?
       :stage-pane staged-pane
       :stage-rect stage-rect
       :focus focus})))

(defn render-work-tab [st]
  ;; Native atoms are realm-owned. The frame stores only the immutable hits.
  (let [hits (atom [])]
    (try (render-work-rows st hits)
         (finally (ec.atom/dispose! hits)))))

;; ── Floating Overlays (Live REPL `Ctrl+g :`, Command Palette `Alt+x`, Reply) ─

(defn matching-commands [query]
  (let [cmds (vals @*commands*)]
    (vec (sort-by #(str (:id %))
                  (filter #(or (= (count query) 0)
                               (contains-ci? (str (:id %) " " (:doc %) " " (:category %)) query))
                          cmds)))))

(defn matching-buffers [st query]
  (let [tabs (or (:tabs st) [])
        q (trim (str (or query "")))]
    (loop [i 0 acc []]
      (if (>= i (count tabs))
        acc
        (let [t (nth tabs i)
              pane (active-pane-obj t)
              tstate (tab-state-summary t)
              hay (str (:id t) " " (:name t) " " (or (:project t) "") " "
                       (or (:harness t) "") " " tstate " " (or (:cwd pane) ""))]
          (recur (+ i 1)
                 (if (or (= (count q) 0) (contains-ci? hay q))
                   (conj acc {:idx (+ i 1) :tab t :state tstate :pane pane})
                   acc)))))))

(defn open-buffers-overlay! []
  (let [st @*state*
        tabs (or (:tabs st) [])
        act-id (:active-tab st)
        init-sel (loop [i 0]
                   (cond
                     (>= i (count tabs)) 0
                     (= (:id (nth tabs i)) act-id) i
                     :else (recur (+ i 1))))]
    (reset! *state* (assoc st :overlay {:kind :buffers :buf "" :sel init-sel :scroll 0}))))

(defn matching-columns [st query]
  (let [items (mapcat
                (fn [tab]
                  (if (= (:kind tab) :work)
                    [{:tab tab :state "work" :label "Work rail"}]
                    (map-indexed
                      (fn [i pane]
                        {:tab tab :pane pane :state (:state pane)
                         :label (str (:name tab) (when (> (count (:panes tab)) 1)
                                                   (str " / " (+ i 1)))
                                     (when (seq (:title pane)) (str " · " (:title pane))))})
                      (:panes tab))))
                (:tabs st))]
    (vec (keep-indexed
           (fn [i entry]
             (let [{:keys [tab pane state label]} entry]
               (when (contains-ci? (str label " " (:id pane) " " (:cwd pane)
                                       " " (:project tab) " " (:harness pane) " " state)
                                   (trim (or query "")))
                 (assoc entry :idx (+ i 1)))))
           items))))

(defn overview-items [st query]
  (if (= (get-in st [:overlay :kind]) :columns)
    (matching-columns st query)
    (matching-buffers st query)))

(defn open-columns-overview! []
  (let [st @*state*
        tab (active-tab-obj st)
        pane-id (if (= (:kind tab) :work)
                  (when (= (get-in st [:work :focus]) :stage)
                    (:id (:pane (work-staged-entry st))))
                  (:active-pane tab))
        sel (first (keep-indexed (fn [i entry]
                                  (when (= (:id (:pane entry)) pane-id) i))
                                (matching-columns st "")))]
    (swap! *state* assoc :overlay {:kind :columns :buf "" :sel (or sel 0) :scroll 0})))

(defn open-overview-column! [{:keys [tab pane]}]
  (when tab
    (if (= (:kind tab) :work)
      (do (focus-tab! (:id tab))
          (when (not= (get-in @*state* [:work :view]) :triage)
            (set-work-view! :triage))
          (focus-work-rail!))
      (let [pid (:id pane)
            work-st (-> @*state*
                        (assoc-in [:work :view] :triage)
                        (assoc-in [:work :filter] "")
                        (assoc-in [:work :filtering?] false))
            parked? (= (get-in @*triage-buckets* [(:id tab) "bucket"]) "parked")
            prev @*triage-mode*
            mode (if parked? :parked (if (= prev :parked) :project prev))
            _ (reset! *triage-mode* mode)
            idx (first (keep-indexed (fn [i item] (when (= (:pane-id item) pid) i))
                                     (work-view-items work-st)))]
        (if (some? idx)
          (do (reset! *state* (cond-> work-st
                                (not= prev :parked) (assoc-in [:work :prev-triage-mode] prev)))
              (focus-tab! (:id (find-tab-by-ref work-st "Work")))
              (swap! *state* assoc-in [:work :sel] idx)
              (focus-work-stage!))
          (do (reset! *triage-mode* prev)
              (focus-tab! (:id tab))
              (swap! *state* update :tabs
                     (fn [tabs] (mapv #(if (= (:id %) (:id tab)) (assoc % :active-pane pid) %) tabs)))))))))

(defn render-overlay [st]
  (let [ov (:overlay st)]
    (if (nil? ov)
      ""
      (let [pal (theme-palette (:theme st))
            rows (:rows st)
            cols (:cols st)
            kind (:kind ov)
            buf (:buf ov)]
        (cond
          (= kind :copilot)
          (let [res-row (max 2 (- rows 2))
                res2-row (max 2 (- rows 1))
                prompt (str " ✦ Prism> " buf "▏")
                res-txt (if (> (count (or (:result ov) "")) 0)
                          (str " ✦ " (:result ov))
                          " Ask anything across tabs, inbox, or mux config (Enter run · Esc close)")
                res-lines (String/split res-txt "\n")
                l1 (or (first res-lines) "")
                l2 (or (second res-lines) "")]
            (str "\u001b[" res-row ";1H" (ansi-bg (:panel-bg pal)) (ansi-fg (:accent pal))
                 (pad-or-trunc l1 cols) ansi-reset
                 "\u001b[" res2-row ";1H" (ansi-bg (:panel-bg pal)) (ansi-fg (:text pal))
                 (pad-or-trunc l2 cols) ansi-reset
                 "\u001b[" rows ";1H" (ansi-bg (:brand-bg pal)) (ansi-fg (:brand-fg pal)) ansi-bold
                 (pad-or-trunc prompt cols) ansi-reset))

          (= kind :repl)
          (let [res-row (max 2 (- rows 1))
                prompt (str " λ repl> " buf "▏")
                res-txt (if (> (count (or (:result ov) "")) 0)
                          (str " ⇒ " (:result ov))
                          " Enter eval · Esc close · try (*tabs*), (grep-panes \"...\"), (save-layout! \"dev\")")]
            (str "\u001b[" res-row ";1H" (ansi-bg (:panel-bg pal)) (ansi-fg (:accent pal))
                 (pad-or-trunc res-txt cols) ansi-reset
                 "\u001b[" rows ";1H" (ansi-bg (:brand-bg pal)) (ansi-fg (:brand-fg pal)) ansi-bold
                 (pad-or-trunc prompt cols) ansi-reset))

          (= kind :snooze)
          (let [prompt (str " ⏾ snooze \"" (:title ov) "\":  "
                            (join "  ·  " (map (fn [[k lbl _]] (str k " " lbl)) wm/snooze-presets))
                            "  ·  Esc cancel")]
            (str "\u001b[" rows ";1H" (ansi-bg (:prefix-bg pal)) (ansi-fg (:prefix-fg pal)) ansi-bold
                 (pad-or-trunc prompt cols) ansi-reset))

          (= kind :thread-reply)
          (let [prompt (str " ✉ reply to \"" (:title ov) "\" (Enter send · Esc cancel)> " buf "▏")]
            (str "\u001b[" rows ";1H" (ansi-bg (:prefix-bg pal)) (ansi-fg (:prefix-fg pal)) ansi-bold
                 (pad-or-trunc prompt cols) ansi-reset))

          (= kind :reply)
          (let [prompt (str " ↵ reply [" (:target-name ov) "]> " buf "▏")]
            (str "\u001b[" rows ";1H" (ansi-bg (:prefix-bg pal)) (ansi-fg (:prefix-fg pal)) ansi-bold
                 (pad-or-trunc prompt cols) ansi-reset))

          (or (= kind :peek) (= kind :job-card))
          (let [lines (or (:lines ov) [])
                scroll (or (:scroll ov) 0)
                title (if (= kind :job-card) (str " " (:path ov)) (str " 📄 PEEK: " (or (:path ov) "") "  [j/k scroll · r roster · c copilot.bl.org · Esc close]"))
                box-top 2
                box-h (max 6 (- rows 3))
                hdr (str "\u001b[" box-top ";1H" (ansi-bg (:bar-bg pal)) (ansi-fg (:accent pal)) ansi-bold
                         (pad-or-trunc title cols) ansi-reset)
                body (loop [i 0 acc ""]
                       (if (>= i (- box-h 1))
                         acc
                         (let [li (+ scroll i)
                               ln (if (< li (count lines)) (nth lines li) "")
                               tln (trim ln)
                               fg (cond
                                    (starts-with? tln "* ") (:accent pal)
                                    (starts-with? tln "** ") (:warn pal)
                                    (starts-with? tln "#+") (:muted pal)
                                    :else (:text pal))]
                           (recur (+ i 1)
                                  (str acc "\u001b[" (+ box-top 1 i) ";1H" (ansi-bg (:surface pal)) (ansi-fg fg)
                                       (pad-or-trunc (str " " ln) cols) ansi-reset)))))]
            (str hdr body))

          (= kind :share)
          (let [tab-mode (or (:tab ov) :mine)
                presets ["view" "pair" "full"]
                preset-labels ["View (read)" "Pair (read+write)" "Full + REPL (read+write+eval)"]
                p-idx (mod (or (:preset-idx ov) 2) 3)
                cur-preset (nth presets p-idx)
                cur-scope (str (or (:scope ov) ""))
                editing-scope? (boolean (:editing-scope ov))
                editing-uri? (boolean (:editing-uri ov))
                users (or (:users ov) (discover-workstation-users))
                invites (extract-inbox-invites (get-in st [:work :messages]))
                peers-list @*peers*
                box-w (min (- cols 4) 78)
                top-r 2
                left-c (max 2 (quot (- cols box-w) 2))
                hdr (pad-or-trunc
                      (str "  🤝 LOOMUX SHARE & PEERS · "
                           (if (= tab-mode :mine) "[1: Share Mine]  2: Peers & Invites" " 1: Share Mine  [2: Peers & Invites]"))
                      box-w)
                status-ln (pad-or-trunc (str "  " (or (:msg ov) "Tab: preset · s: scope · Enter: grant/revoke · i: send via Inbox · 1/2: switch · Esc: close")) box-w)]
            (if (= tab-mode :mine)
              (let [sel (if (empty? users) 0 (min (max 0 (or (:sel ov) 0)) (- (count users) 1)))
                    preset-ln (pad-or-trunc (str "  Preset (Tab): " (nth preset-labels p-idx)) box-w)
                    scope-ln (pad-or-trunc (str "  Scope (s): "
                                                (if editing-scope? (str buf "▏  [Enter confirm]")
                                                    (if (> (count cur-scope) 0) cur-scope "All sessions (press s to filter, e.g. Ora-C)")))
                                           box-w)
                    rows-ansi
                    (if (empty? users)
                      (str "\u001b[" (+ top-r 4) ";" left-c "H" (ansi-bg (:panel-bg pal)) (ansi-fg (:muted pal))
                           (pad-or-trunc "  No peers configured" box-w) ansi-reset)
                      (loop [i 0 acc ""]
                        (if (>= i (min 8 (count users)))
                          acc
                          (let [u (nth users i)
                                uname (:user u)
                                g (get @*grants* uname)
                                s? (= i sel)
                                badge (if g
                                        (str "● SHARED [" (join "," (:caps g))
                                             (when (> (count (:scope g)) 0) (str " · " (:scope g))) "]")
                                        "○ private")
                                line (pad-or-trunc (str (if s? "▸ " "  ") "@" uname "  (port " (:port u) ")   " badge) box-w)]
                            (recur (+ i 1)
                                   (str acc "\u001b[" (+ top-r 4 i) ";" left-c "H"
                                        (if s? (str (ansi-bg (:sel-bg pal)) (ansi-fg (:sel-fg pal)) ansi-bold)
                                               (str (ansi-bg (:panel-bg pal)) (ansi-fg (if g (:done pal) (:text pal)))))
                                        line ansi-reset))))))]
                (str "\u001b[" top-r ";" left-c "H" (ansi-bg (:brand-bg pal)) (ansi-fg (:brand-fg pal)) ansi-bold hdr ansi-reset
                     "\u001b[" (+ top-r 1) ";" left-c "H" (ansi-bg (:bar-bg pal)) (ansi-fg (:accent pal)) preset-ln ansi-reset
                     "\u001b[" (+ top-r 2) ";" left-c "H" (ansi-bg (:bar-bg pal)) (ansi-fg (:text pal)) scope-ln ansi-reset
                     "\u001b[" (+ top-r 3) ";" left-c "H" (ansi-bg (:panel-bg pal)) (ansi-fg (:muted pal)) (pad-or-trunc "  Teammates (Enter toggle grant · i send invite to Station Inbox):" box-w) ansi-reset
                     rows-ansi
                     "\u001b[" (+ top-r 5 (max 1 (min 8 (count users)))) ";" left-c "H" (ansi-bg (:bar-bg pal)) (ansi-fg (:muted pal)) status-ln ansi-reset))
              (let [combined (into (vec (map #(assoc % :item-kind :invite) invites))
                                   (vec (map #(assoc % :item-kind :peer) peers-list)))
                    sel (if (empty? combined) 0 (min (max 0 (or (:sel ov) 0)) (- (count combined) 1)))
                    uri-ln (pad-or-trunc (if editing-uri?
                                           (str "  Paste URI: " buf "▏  [Enter connect]")
                                           "  Press p to paste loomux://peer?... URI · Enter accept invite · x disconnect peer")
                                         box-w)
                    rows-ansi
                    (if (empty? combined)
                      (str "\u001b[" (+ top-r 3) ";" left-c "H" (ansi-bg (:panel-bg pal)) (ansi-fg (:muted pal))
                           (pad-or-trunc "  No connected peers or pending invites yet. Ask a teammate to share or press p." box-w) ansi-reset)
                      (loop [i 0 acc ""]
                        (if (>= i (min 9 (count combined)))
                          acc
                          (let [it (nth combined i)
                                s? (= i sel)
                                line (if (= (:item-kind it) :invite)
                                       (pad-or-trunc (str (if s? "▸ " "  ") "✉ INVITE from @" (:from it)
                                                          (when (> (count (str (or (:scope it) ""))) 0) (str " [" (:scope it) "]"))
                                                          (if (:connected it) " (connected)" "  [Enter to Accept]")) box-w)
                                       (pad-or-trunc (str (if s? "▸ " "  ") "● PEER @" (:name it) " (" (:host it) ":" (:port it) ")"
                                                          (when (> (count (str (or (:scope it) ""))) 0) (str " · " (:scope it)))
                                                          "  [x disconnect]") box-w))]
                            (recur (+ i 1)
                                   (str acc "\u001b[" (+ top-r 3 i) ";" left-c "H"
                                        (if s? (str (ansi-bg (:sel-bg pal)) (ansi-fg (:sel-fg pal)) ansi-bold)
                                               (str (ansi-bg (:panel-bg pal)) (ansi-fg (if (= (:item-kind it) :invite) (:accent pal) (:done pal)))))
                                        line ansi-reset))))))]
                (str "\u001b[" top-r ";" left-c "H" (ansi-bg (:brand-bg pal)) (ansi-fg (:brand-fg pal)) ansi-bold hdr ansi-reset
                     "\u001b[" (+ top-r 1) ";" left-c "H" (ansi-bg (:bar-bg pal)) (ansi-fg (:text pal)) uri-ln ansi-reset
                     "\u001b[" (+ top-r 2) ";" left-c "H" (ansi-bg (:panel-bg pal)) (ansi-fg (:muted pal)) (pad-or-trunc "  Pending Inbox Invites & Connected Peer REPLs:" box-w) ansi-reset
                     rows-ansi
                     "\u001b[" (+ top-r 4 (max 1 (min 9 (count combined)))) ";" left-c "H" (ansi-bg (:bar-bg pal)) (ansi-fg (:muted pal)) status-ln ansi-reset))))

          (or (= kind :buffers) (= kind :columns))
          (let [columns? (= kind :columns)
                all-n (count (overview-items st ""))
                matches (overview-items st buf)
                m-n (count matches)
                sel (if (= m-n 0) 0 (min (max 0 (or (:sel ov) 0)) (- m-n 1)))
                max-list-h (max 1 (- rows 5))
                win-h (max 1 (min (max 1 m-n) max-list-h))
                raw-scroll (or (:scroll ov) 0)
                scroll (cond
                         (= m-n 0) 0
                         (< sel raw-scroll) sel
                         (>= sel (+ raw-scroll win-h)) (+ (- sel win-h) 1)
                         :else (min raw-scroll (max 0 (- m-n win-h))))
                box-w (min (- cols 4) 86)
                box-h (+ 3 win-h)
                top-r (max 2 (quot (- rows box-h) 2))
                left-c (max 2 (quot (- cols box-w) 2))
                active-id (:active-tab st)
                count-txt (if (= m-n all-n) (str all-n) (str m-n "/" all-n))
                scroll-txt (if (> m-n win-h)
                             (str "  [" (+ scroll 1) "-" (min m-n (+ scroll win-h)) " of " m-n "]")
                             "")
                hdr (pad-or-trunc (str (if columns? "  COLUMNS" "  BUFFERS") " (" count-txt ")" scroll-txt) box-w)
                filter-line (pad-or-trunc (str "  Filter: " buf "▏") box-w)
                list-ansi
                (if (= m-n 0)
                  (str "\u001b[" (+ top-r 2) ";" left-c "H"
                       (ansi-bg (:panel-bg pal)) (ansi-fg (:muted pal))
                       (pad-or-trunc "  No matches" box-w) ansi-reset)
                  (loop [i 0 acc ""]
                    (if (>= i win-h)
                      acc
                      (let [mi (+ scroll i)
                            entry (nth matches mi)
                            t (:tab entry)
                            tstate (:state entry)
                            s? (= mi sel)
                            act? (if columns?
                                   (if (= (:kind t) :work)
                                     (and (= (:id t) active-id) (= (get-in st [:work :focus]) :rail))
                                     (= (:id (:pane entry))
                                        (if (= (:kind (active-tab-obj st)) :work)
                                          (get-in st [:work :stage-pane-id])
                                          (:active-pane (active-tab-obj st)))))
                                   (= (:id t) active-id))
                            unread? (and (:unread t) (not act?))
                            icon (cond
                                   (= tstate "work")    "◈"
                                   (= tstate "blocked") "!"
                                   (= tstate "stuck")   "?"
                                   (= tstate "working") "◉"
                                   (= tstate "done")    "✓"
                                   unread?              "●"
                                   :else                "○")
                            idx-s (let [s (str (:idx entry))]
                                    (if (< (count s) 2) (str " " s) s))
                            nm (str (or (:label entry) (:name t) "tab"))
                            proj (str (or (:project t) ""))
                            har (str (or (:harness t) ""))
                            p-cnt (count (or (:panes t) []))
                            meta-parts (cond-> []
                                         (and (> (count proj) 0) (not= proj nm) (not= (:kind t) :work))
                                         (conj proj)
                                         (and (> (count har) 0) (not= har "shell"))
                                         (conj har)
                                         (> p-cnt 1)
                                         (conj (str p-cnt "p"))
                                         (and (not= tstate "idle") (not= tstate "work"))
                                         (conj tstate))
                            meta-s (if (> (count meta-parts) 0)
                                     (str "  [" (join " · " meta-parts) "]")
                                     "")
                            line (str (if s? " ▸ " "   ")
                                      (if act? "*" " ")
                                      idx-s " " icon " " nm meta-s)
                            row-fg (cond
                                     s? (:sel-fg pal)
                                     (= tstate "blocked") (:blocked pal)
                                     (= tstate "stuck") (:unread pal)
                                     (= tstate "working") (:working pal)
                                     (= tstate "done") (:done pal)
                                     unread? (:unread pal)
                                     act? (:accent pal)
                                     :else (:text pal))]
                        (recur (+ i 1)
                               (str acc "\u001b[" (+ top-r 2 i) ";" left-c "H"
                                    (if s?
                                      (str (ansi-bg (:sel-bg pal)) (ansi-fg (:sel-fg pal)) ansi-bold)
                                      (str (ansi-bg (:panel-bg pal)) (ansi-fg row-fg) (if act? ansi-bold "")))
                                    (pad-or-trunc line box-w) ansi-reset))))))
                foot (pad-or-trunc (if columns?
                                     "  Enter open · ↑↓/Tab move · PgUp/Dn page · Esc cancel"
                                     "  Enter switch · ↑↓/Tab move · PgUp/Dn page · Ctrl+x close · Esc cancel") box-w)]
            (str "\u001b[" top-r ";" left-c "H" (ansi-bg (:brand-bg pal)) (ansi-fg (:brand-fg pal)) ansi-bold hdr ansi-reset
                 "\u001b[" (+ top-r 1) ";" left-c "H" (ansi-bg (:surface pal)) (ansi-fg (:text pal)) ansi-bold filter-line ansi-reset
                 list-ansi
                 "\u001b[" (+ top-r 2 win-h) ";" left-c "H" (ansi-bg (:bar-bg pal)) (ansi-fg (:bar-fg pal)) foot ansi-reset))

          (= kind :palette)
          (let [cmds (matching-commands buf)
                show-n (min 8 (count cmds))
                sel (if (empty? cmds) 0 (min (max 0 (or (:sel ov) 0)) (- (count cmds) 1)))
                start-row (max 2 (- rows show-n 1))
                list-ansi
                (loop [i 0 acc ""]
                  (if (>= i show-n)
                    acc
                    (let [c (nth cmds i)
                          act? (= i sel)
                          line (str "  " (name (:id c)) "  —  " (or (:doc c) "")
                                    (if (:key c) (str "  [" (:key c) "]") ""))]
                      (recur (+ i 1)
                             (str acc "\u001b[" (+ start-row i) ";1H"
                                  (if act? (str (ansi-bg (:sel-bg pal)) (ansi-fg (:sel-fg pal)) ansi-bold)
                                           (str (ansi-bg (:panel-bg pal)) (ansi-fg (:text pal))))
                                  (pad-or-trunc line cols) ansi-reset)))))
                prompt (str " ⌘ cmd> " buf "▏")]
            (str list-ansi
                 "\u001b[" rows ";1H" (ansi-bg (:brand-bg pal)) (ansi-fg (:brand-fg pal)) ansi-bold
                 (pad-or-trunc prompt cols) ansi-reset))

          (= kind :new-agent)
          (let [harnesses ["claude" "agy" "codex" "gemini" "opencode" "shell"]
                h-idx (or (:harness-idx ov) 0)
                cur-h (nth harnesses (mod h-idx (count harnesses)))
                yolo? (boolean (:yolo ov))
                q (trim (str (or buf "")))
                path-q? (new-agent-path-query? q)
                matches (new-agent-matches st ov q)
                show-n (min 7 (count matches))
                sel (if (empty? matches) -1 (min (max -1 (or (:sel ov) -1)) (- (count matches) 1)))
                box-w (min (- cols 4) 74)
                box-h (+ 7 (max 1 show-n))
                top-r (max 2 (quot (- rows box-h) 2))
                left-c (max 2 (quot (- cols box-w) 2))
                hdr (pad-or-trunc (str (if (:thread-id ov) "  THREAD → PROJECT · start a session · " "  NEW AGENT IN FOLDER · ")
                                       (if yolo? "⚡ YOLO ON (Ctrl+y)" "YOLO OFF (Ctrl+y)")) box-w)
                pills (join " " (map (fn [h] (if (= h cur-h) (str "[" h "]") (str " " h " "))) harnesses))
                pill-line (pad-or-trunc (str "  Model (←→): " pills) box-w)
                path-line (pad-or-trunc (str (if path-q? "  Folder: " "  Project: ") buf "▏"
                                             (cond (and @*project-scan* (not path-q?)) "   (loading projects…)"
                                                   (= (count q) 0) "   (type to filter · / or ~ for a path · Tab completes)"
                                                   :else ""))
                                        box-w)
                hint-line (pad-or-trunc (cond
                                          (and (>= sel 0) (< sel (count matches)))
                                          (str "  ↳ Enter opens " cur-h " in " (:path (nth matches sel)))
                                          path-q?
                                          (str "  ↳ Enter opens " cur-h " in " (expand-tilde q) " (created if new)")
                                          @*project-scan* "  Searching projects…"
                                          (not (get-in st [:work :projects-loaded?])) "  Project scan failed. Type a path or reopen to retry."
                                          (> (count q) 0)
                                          (str "  ↳ Enter opens " cur-h " in " (new-agent-typed-path ov q) " (created if new)")
                                          :else "  ↳ Start with / or ~ to type a folder path") box-w)
                list-ansi
                (if (= show-n 0)
                  (str "\u001b[" (+ top-r 4) ";" left-c "H" (ansi-bg (:panel-bg pal)) (ansi-fg (:muted pal))
                       (pad-or-trunc (cond path-q? "  (No matching folder — Enter creates it)"
                                          @*project-scan* "  Loading projects…"
                                          (not (get-in st [:work :projects-loaded?])) "  Project list unavailable"
                                          :else "  (No matching project — Enter creates the folder)") box-w) ansi-reset)
                  (loop [i 0 acc ""]
                    (if (>= i show-n)
                      acc
                      (let [pr (nth matches i)
                            s? (= i sel)
                            line (str "  " (if s? "▸ " "  ") (:name pr) (if (:here pr) " · here" "")
                                      (if (> (count (or (:branch pr) "")) 0) (str " [" (:branch pr) "]") "")
                                      "  " (:path pr))]
                        (recur (+ i 1)
                               (str acc "\u001b[" (+ top-r 4 i) ";" left-c "H"
                                    (if s? (str (ansi-bg (:sel-bg pal)) (ansi-fg (:sel-fg pal)) ansi-bold)
                                           (str (ansi-bg (:panel-bg pal)) (ansi-fg (:text pal))))
                                    (pad-or-trunc line box-w) ansi-reset))))))
                foot (pad-or-trunc "  Enter launch · Tab/⇧Tab complete · ←→ model · Ctrl+y yolo · Esc cancel" box-w)]
            (str "\u001b[" top-r ";" left-c "H" (ansi-bg (:brand-bg pal)) (ansi-fg (:brand-fg pal)) ansi-bold hdr ansi-reset
                 "\u001b[" (+ top-r 1) ";" left-c "H" (ansi-bg (:panel-bg pal)) (ansi-fg (:accent pal)) pill-line ansi-reset
                 "\u001b[" (+ top-r 2) ";" left-c "H" (ansi-bg (:surface pal)) (ansi-fg (:text pal)) ansi-bold path-line ansi-reset
                 "\u001b[" (+ top-r 3) ";" left-c "H" (ansi-bg (:panel-bg pal)) (ansi-fg (:muted pal)) hint-line ansi-reset
                 list-ansi
                 "\u001b[" (+ top-r 4 (max 1 show-n)) ";" left-c "H" (ansi-bg (:bar-bg pal)) (ansi-fg (:bar-fg pal)) foot ansi-reset))

          (= kind :mobile-qr)
          (let [qr-lines (or (:lines ov) [])
                url (or (:url ov) (mobile-connect-url))
                box-w (min (- cols 2) (max 44 (+ (count url) 6)))
                box-h (+ (count qr-lines) 6)
                top-r (max 2 (quot (- rows box-h) 2))
                left-c (max 2 (quot (- cols box-w) 2))
                hdr (pad-or-trunc "  LOOMUX ANDROID · SCAN TO INSTALL & PAIR" box-w)
                url-line (pad-or-trunc (str "  " url) box-w)
                foot (pad-or-trunc "  Esc / q / Alt+m to close" box-w)
                blank (pad-or-trunc "" box-w)
                qr-ansi
                (loop [i 0 acc ""]
                  (if (>= i (count qr-lines))
                    acc
                    (let [ql (nth qr-lines i)
                          ;; Center 33-col QR inside box-w
                          qr-w 33
                          pad-l (max 1 (quot (- box-w qr-w) 2))
                          pad-r (max 0 (- box-w pad-l qr-w))
                          row-pos (+ top-r 2 i)]
                      (recur (+ i 1)
                             (str acc "\u001b[" row-pos ";" left-c "H"
                                  (ansi-bg (:panel-bg pal)) (apply str (repeat pad-l " "))
                                  ql
                                  (ansi-bg (:panel-bg pal)) (apply str (repeat pad-r " "))
                                  ansi-reset)))))]
            (str "\u001b[" top-r ";" left-c "H" (ansi-bg (:brand-bg pal)) (ansi-fg (:brand-fg pal)) ansi-bold hdr ansi-reset
                 "\u001b[" (+ top-r 1) ";" left-c "H" (ansi-bg (:panel-bg pal)) blank ansi-reset
                 qr-ansi
                 "\u001b[" (+ top-r 2 (count qr-lines)) ";" left-c "H" (ansi-bg (:panel-bg pal)) blank ansi-reset
                 "\u001b[" (+ top-r 3 (count qr-lines)) ";" left-c "H" (ansi-bg (:panel-bg pal)) (ansi-fg (:accent pal)) ansi-bold url-line ansi-reset
                 "\u001b[" (+ top-r 4 (count qr-lines)) ";" left-c "H" (ansi-bg (:panel-bg pal)) (ansi-fg (:dim pal)) foot ansi-reset))

          :else "")))))

;; ── Client Frame Delivery ────────────────────────────────────────────────────

(defn send-json-line! [fd obj]
  (when (and (int? fd) (>= fd 0))
    (ec.unix/write fd (ec.data.bytes/from-iolist [(ec.data.codec.json/encode obj) 10]))))

(def *last-bar-ansi* (atom ""))
(def *last-cursor* (atom nil))
(def *last-work-frame* (atom nil))      ;; {:sig :rows :full-at}: Work chrome rows last sent

;; Keep the idle poll interval independent of the frame budget. Use a
;; monotonic clock so a wall-clock adjustment cannot stall pending paints.
(def work-frame-ms 16)
(def *work-stage-pane-id* (atom nil))   ;; pane drawn live on the Work stage
(def *work-paint* (atom {:at 0 :due? false :full? false :chrome-at 0}))
(def *work-stage-live* (atom nil))      ;; {:pane-id :rect} when the stage viewport can be redrawn alone

(defn compose-and-send-frame! [force-full?]
  (when (= (:kind (active-tab-obj @*state*)) :work)
    (let [t (ec.lang.time/monotonic :millisecond)] (reset! *work-paint* {:at t :due? false :full? false :chrome-at t}))
    (try (sync-work-selection!) (catch _ nil)))
  (let [st @*state*
        cfd (:client-fd st)
        tab (active-tab-obj st)]
    (when (and cfd tab)
      (let [bar-ansi (render-top-bar st)
            bar-dirty? (not= bar-ansi @*last-bar-ansi*)
            ov-ansi (render-overlay st)]
        (if (= (:kind tab) :work)
          ;; Native in-process Work Tab render (with live libghostty-vt stage in right column!)
          (let [wres-map (render-work-tab @*state*)
                sp (:stage-pane wres-map)
                _ (reset! *work-stage-pane-id* (when (:live-stage? wres-map) (:id sp)))
                _ (reset! *work-stage-live* (when (and (:live-stage? wres-map) (:vt-fits? wres-map) (nil? (:overlay st)))
                                              {:pane-id (:id sp) :rect (:stage-rect wres-map)}))
                sr (:stage-rect wres-map)
                ;; Damage: resend only chrome rows that differ from the last
                ;; frame sent (rows are immutable strings, so this is a cheap
                ;; compare), and let the live session redraw only its dirty
                ;; rows. Anything that can leave the screen out of step with
                ;; that record (new client, resize, another tab, an overlay, a
                ;; different session on the stage) redraws everything, as does
                ;; a self-heal every 5 s.
                rows-v (:rows wres-map)
                prev @*last-work-frame*
                now-f (now-ms)
                sig [cfd (:id tab) (:cols st) (:rows st) (some? (:overlay st)) (:id sp) sr]
                full? (or (nil? prev) (not= (:sig prev) sig) (> (- now-f (:full-at prev)) 5000) (> (count ov-ansi) 0))
                chrome (if full?
                         (:chrome wres-map)
                         (let [old (:rows prev)]
                           (apply str (keep-indexed (fn [i r] (when (not= r (get old i)) r)) rows-v))))
                _ (reset! *last-work-frame* {:sig sig :rows rows-v :full-at (if full? now-f (:full-at prev))})
                vp (when (and (:live-stage? wres-map) (:vt-fits? wres-map) (some? sp) (some? sr))
                     (ec.vt/render-viewport (:vt-id sp) (:top sr) (:left sr) full?))
                _ (when (and (some? sp) (some? vp))
                    (let [mt (boolean (:mouse-tracking vp))
                          cur-st @*state*]
                      (when (not= (boolean (:mouse-tracking sp)) mt)
                        (let [tabs2 (vec (map (fn [t]
                                                (if (= (:kind t) :work)
                                                  t
                                                  (assoc t :panes (vec (map #(if (= (:id %) (:id sp)) (assoc % :mouse-tracking mt) %) (:panes t))))))
                                              (:tabs cur-st)))]
                          (reset! *state* (assoc cur-st :tabs tabs2))))))
                stage-ansi (if vp (or (:ansi vp) "") "")
                cur-cmd (if (and vp (= (:focus wres-map) :stage) (:cursor-visible vp) (nil? (:overlay st)))
                          (str "\u001b[" (+ (:top sr) (:cursor-row vp)) ";" (+ (:left sr) (:cursor-col vp)) "H\u001b[?25h")
                          "\u001b[?25l")
                frame (str "\u001b[?2026h\u001b[?25l"
                           (if (or full? bar-dirty?) bar-ansi "") chrome stage-ansi ov-ansi ansi-reset
                           cur-cmd "\u001b[?2026l")
                _ (do (reset! *last-bar-ansi* bar-ansi)
                      (reset! *last-cursor* (when (and vp (= (:focus wres-map) :stage))
                                              [(+ (:top sr) (:cursor-row vp)) (+ (:left sr) (:cursor-col vp)) (:cursor-visible vp)])))
                wres (send-json-line! cfd {:type "frame" :data (ec.io.crypto/b64-encode frame)})]
            (when (= wres :closed)
              (ec.unix/close cfd)
              (reset! *state* (assoc @*state* :client-fd nil :client-buf ""))))
          ;; Standard libghostty-vt PTY Tab render!
          (let [_ (reset! *last-work-frame* nil) ;; this tab covers the Work chrome
                _ (reset! *rail-motion* {})
                border-ansi (if force-full? (render-split-borders st tab) "")
                active-pid (:active-pane tab)
                pane-res (reduce
                           (fn [acc p]
                             (let [r (:rect p)
                                   vp (ec.vt/render-viewport (:vt-id p) (:top r) (:left r) force-full?)
                                   act? (= (:id p) active-pid)
                                   p2 (assoc p :mouse-tracking (boolean (:mouse-tracking vp)))]
                               (cond-> (update acc :panes conj p2)
                                 (:dirty vp) (update :ansi str (:ansi vp))
                                 (:dirty vp) (assoc :any-dirty true)
                                 act? (assoc :cur-row (+ (:top r) (:cursor-row vp))
                                             :cur-col (+ (:left r) (:cursor-col vp))
                                             :cur-vis (:cursor-visible vp)
                                             :mouse-tracking (:mouse-tracking vp)))))
                           {:ansi "" :any-dirty false :cur-row 2 :cur-col 1 :cur-vis true :mouse-tracking false :panes []}
                           (:panes tab))]
            (let [cur-st @*state*
                  updated-tabs (vec (map #(if (= (:id %) (:id tab)) (assoc % :panes (:panes pane-res)) %) (:tabs cur-st)))]
              (reset! *state* (assoc cur-st :tabs updated-tabs)))
            (let [cur-sig [(:cur-row pane-res) (:cur-col pane-res) (:cur-vis pane-res)]
                  cur-dirty? (not= cur-sig @*last-cursor*)]
              (when (or force-full? (:any-dirty pane-res) cur-dirty? bar-dirty? (some? (:overlay st)))
                (reset! *last-bar-ansi* bar-ansi)
                (reset! *last-cursor* cur-sig)
                (let [cur-cmd (if (and (:cur-vis pane-res) (nil? (:overlay st)))
                              (str "\u001b[" (:cur-row pane-res) ";" (:cur-col pane-res) "H\u001b[?25h")
                              "\u001b[?25l")
                    frame (str "\u001b[?2026h\u001b[?25l"
                               (if force-full? "\u001b[0m\u001b[2J" "")
                               bar-ansi border-ansi (:ansi pane-res) ov-ansi ansi-reset
                               cur-cmd "\u001b[?2026l")
                    wres (send-json-line! cfd {:type "frame" :data (ec.io.crypto/b64-encode frame)})]
                  (when (= wres :closed)
                    (ec.unix/close cfd)
                    (reset! *state* (assoc @*state* :client-fd nil :client-buf ""))))))))))))

(defn request-work-paint!
  "full? when the rail or headers changed; otherwise only the staged session did."
  [full?]
  (swap! *work-paint* (fn [wp] (assoc wp :due? true :full? (or (:full? wp) full?)))))

(defn send-work-stage-frame!
  "Redraw only the live session on the Work stage (dirty rows and cursor).
   Returns false when a full frame is needed instead."
  []
  (let [st @*state*
        cfd (:client-fd st)
        live @*work-stage-live*
        hit (when live (find-pane-by-ref st (:pane-id live)))
        sp (:pane hit)
        sr (:rect live)]
    (if (or (nil? cfd) (nil? sp) (some? (:overlay st))
            (not= (:id sp) @*work-stage-pane-id*)
            (not= (:kind (active-tab-obj st)) :work))
      false
      (let [vp (ec.vt/render-viewport (:vt-id sp) (:top sr) (:left sr) false)
            in-stage? (= (get-in st [:work :focus]) :stage)
            cur-sig (when in-stage? [(+ (:top sr) (:cursor-row vp)) (+ (:left sr) (:cursor-col vp)) (:cursor-visible vp)])
            ;; A space typed at the prompt moves the cursor without changing a cell.
            cur-moved? (not= cur-sig @*last-cursor*)
            cur-cmd (if (and in-stage? (:cursor-visible vp))
                      (str "\u001b[" (first cur-sig) ";" (second cur-sig) "H\u001b[?25h")
                      "\u001b[?25l")]
        (swap! *work-paint* assoc :at (ec.lang.time/monotonic :millisecond) :due? false :urgent? false)
        (reset! *last-cursor* cur-sig)
        (when (or (:dirty vp) cur-moved?)
          (let [frame (str "\u001b[?2026h\u001b[?25l" (or (:ansi vp) "") ansi-reset cur-cmd "\u001b[?2026l")
                wres (send-json-line! cfd {:type "frame" :data (ec.io.crypto/b64-encode frame)})]
            (when (= wres :closed)
              (ec.unix/close cfd)
              (reset! *state* (assoc @*state* :client-fd nil :client-buf "")))))
        true))))

(defn work-poll-ms [wp now]
  (cond
    (and (:due? wp) (:urgent? wp)) 0
    (or (:due? wp) @*motion-due*) (max 0 (min 25 (- (+ (:at wp) work-frame-ms) now)))
    :else 25))

(defn maybe-flush-work-paint! []
  (let [wp @*work-paint*
        now (ec.lang.time/monotonic :millisecond)]
    (when (and (:due? wp) (or (:urgent? wp) (>= (- now (:at wp)) work-frame-ms)))
      (cond
        (not= (:kind (active-tab-obj @*state*)) :work)
        (reset! *work-paint* (assoc wp :due? false :full? false))
        ;; Ages and dots in the rail refresh once a second while a session prints.
        (or (:full? wp) (>= (- now (:chrome-at wp)) 1000) (not (send-work-stage-frame!)))
        (compose-and-send-frame! true)))))

;; ── Work Tab Key & Mouse Input ───────────────────────────────────────────────

(defn harness-cmd-and-args [harness yolo?]
  (cond
    ;; A known id binds the pane before Claude's first hook; hooks follow /clear and /resume.
    (= harness "claude")   ["claude" (into ["--session-id" (conv/new-session-id)]
                                           (if yolo? ["--dangerously-skip-permissions"] []))]
    (= harness "codex")    ["codex"  (if yolo? ["--dangerously-bypass-approvals-and-sandbox"] [])]
    (= harness "gemini")   ["gemini" (if yolo? ["--yolo"] [])]
    (= harness "agy")      ["agy" (if yolo? ["--foreground" "--yolo"] ["--foreground"])]
    (= harness "opencode") ["opencode" []]
    :else                  [(default-shell) []]))

(defn spawn-harness-for-project! [proj harness]
  (let [yolo? (boolean (:yolo proj))
        [cmd args] (harness-cmd-and-args harness yolo?)
        raw-dir (let [d (:path proj)] (if (and (string? d) (> (count (trim d)) 0)) (expand-tilde d) (ec.sys/cwd)))
        created-dir? (and (not (ec.io.fs/dir? raw-dir))
                          (try (ec.io.fs/mkdir-p raw-dir) true (catch _ false)))
        pname (let [n (trim (str (or (:name proj) "")))]
                (if (> (count n) 0) n (path-basename raw-dir)))
        tname (str harness "·" pname)]
    (when created-dir?
      (try (refresh-projects!) (catch _ nil)))
    (create-tab! tname cmd args raw-dir true nil {:project pname :harness harness :yolo yolo?})
    (reset! *state* (assoc @*state* :status-msg (str "Opened " harness " in " raw-dir)))
    (compose-and-send-frame! true)))

(defn dispatch-message-to-agent! [msg]
  (let [topic (str (or (get msg "topic") "task"))
        title (str (or (get msg "title") "inbox"))
        projs (get-in @*state* [:work :projects] [])
        matched (first (filter #(contains-ci? topic (:name %)) projs))
        cwd (if matched (:path matched) (ec.sys/cwd))
        pname (if matched (:name matched) (path-basename cwd))
        tname (str "claude·" (pad-or-trunc title 16))]
    (let [yolo? (boolean (get msg "yolo"))
          [cmd args] (harness-cmd-and-args "claude" yolo?)]
      (create-tab! tname cmd args cwd true nil
                   {:project pname :harness "claude" :yolo yolo? :station-thread (get msg "id")}))
    (reset! *state* (assoc @*state* :status-msg (str "Dispatched thread " (get msg "id"))))
    (compose-and-send-frame! true)))

(defn set-triage-mode!
  "Organise the triage rail :project | :status | :parked (P toggles back)."
  [mode]
  (let [prev @*triage-mode*]
    (reset! *triage-mode* mode)
    (reset! *state* (cond-> (assoc-in @*state* [:work :sel] 0)
                      (not= prev :parked) (assoc-in [:work :prev-triage-mode] prev)))
    (save-triage-state!)
    (compose-and-send-frame! true)))

(defn stage-tab!
  "Show the Work tab's triage with `tab-id` selected and enter its session."
  [tab-id]
  (let [wt (or (work-tab @*state*) (first (:tabs @*state*)))]
    (when wt (activate-tab! (:id wt)))
    (reset! *state* (-> @*state* (assoc-in [:work :view] :triage) (assoc-in [:work :filter] "")
                        (assoc-in [:work :filtering?] false) (assoc-in [:work :jump] nil)))
    (let [find-idx (fn [] (first (keep-indexed (fn [i it] (when (= (:tab-id it) tab-id) i))
                                               (:visible (work-triage-partition @*state*)))))
          try-mode (fn [mode] (reset! *triage-mode* mode) (find-idx))
          prev-mode @*triage-mode*
          archived? (= (get-in @*triage-buckets* [(str tab-id) "bucket"]) "archived")
          _ (when archived? (set-triage-bucket! tab-id "active" ""))
          idx (or (find-idx)
                  (try-mode (or (get-in @*state* [:work :prev-triage-mode]) :project))
                  (try-mode :project)
                  (try-mode :parked)
                  (do (reset! *triage-mode* prev-mode) nil))]
      (when (and (= @*triage-mode* :parked) (not= prev-mode :parked))
        (swap! *state* assoc-in [:work :prev-triage-mode] prev-mode))
      (reset! *state* (-> @*state* (assoc-in [:work :sel] (or idx 0))
                          (assoc-in [:work :focus] :rail) (assoc-in [:work :stage-pane-id] nil)))
      (if (some? idx)
        (focus-work-stage!)
        (compose-and-send-frame! true)))))

(defn reselect-thread!
  "Keep the inbox cursor on thread `tid` after an action re-sorts the list."
  [tid]
  (let [idx (first (keep-indexed (fn [i th] (when (= (str (:id th)) (str tid)) i))
                                 (work-view-items @*state*)))]
    (when (some? idx)
      (reset! *state* (assoc-in @*state* [:work :sel] idx)))))

(defn mark-thread-read! [th]
  (swap! *read-threads* assoc (str (:id th)) (now-ms))
  (save-triage-state!))

(defn claim-thread! [th]
  (let [tid (str (:id th))
        mid (str (or (:latest-msg-id th) tid))]
    (swap! *claimed-threads* assoc tid (now-ms))
    (swap! *claimed-threads* assoc mid (now-ms))
    (swap! *read-threads* assoc tid (now-ms))
    (save-triage-state!)))

(defn finish-thread!
  "Done: hide the thread here and mark it handled on the Station."
  [th]
  (archive-inbox-msg! (:id th) false)
  (when (not= (:latest-msg-id th) (:id th))
    (swap! *archived-inbox* assoc (str (:latest-msg-id th)) (now-ms))
    (save-triage-state!))
  (set-status-msg! (str "Done: " (:title th))))

(defn snooze-thread!
  "Fold a thread away until `until-ms` (nil wakes it now)."
  [th until-ms]
  (if until-ms
    (swap! *snoozed-threads* assoc (str (:id th)) until-ms)
    (swap! *snoozed-threads* dissoc (str (:id th))))
  (save-triage-state!))

(defn open-thread-reply! [th draft]
  (mark-thread-read! th)
  (reselect-thread! (:id th))
  (reset! *state* (assoc @*state* :overlay {:kind :thread-reply :buf (str (or draft "")) :thread-id (:id th)
                                            :reply-id (:latest-msg-id th) :topic (:topic th)
                                            :title (:title th)}))
  (compose-and-send-frame! true))

(defn assign-thread!
  "Record which project a thread belongs to (by :copilot, :you or :topic)."
  [tid assignment]
  (swap! *thread-assign* assoc (str tid) assignment)
  (save-triage-state!))

(defn thread-copilot-text [th]
  (let [msgs (wm/thread-messages (get-in @*state* [:work :messages] []) (:id th))]
    (join "\n\n" (map #(str (get % "sender") ": " (get % "body")) (take-last 4 msgs)))))

(defn assign-thread-with-copilot!
  "Ask the copilot (stellar.core.harness) where a thread belongs, what it asks of you
   and the next step it proposes; falls back to the topic. Calls (then
   thread) when done. `quiet?` (background proposals) leaves the status bar
   and cursor alone and records nothing when the copilot is unavailable."
  ([th then] (assign-thread-with-copilot! th then false))
  ([th then quiet?]
   (let [tid (str (:id th))
         projs (get-in @*state* [:work :projects] [])
         hint (join ", " (map :name (take 60 projs)))
         finish! (fn [assignment note]
                   (when assignment (assign-thread! tid assignment))
                   (reset! *state* (cond-> (update-in @*state* [:work :assigning] dissoc tid)
                                     (not quiet?) (assoc :status-msg note)))
                   (when-not quiet? (reselect-thread! tid))
                   (compose-and-send-frame! true)
                   (when then
                     (then (or (first (filter #(= (:id %) tid) (inbox-thread-items @*state*))) th))))
         by-topic (fn []
                    (let [p (wm/match-project projs (:topic th))]
                      {"project" (if p (:name p) "") "path" (if p (str (:path p)) "")
                       "brief" "" "prompt" "" "by" "topic"}))]
     (when (not (get-in @*state* [:work :projects-loaded?])) (try (refresh-projects!) (catch _ nil)))
     (reset! *state* (cond-> (assoc-in @*state* [:work :assigning tid] true)
                       (not quiet?) (assoc :status-msg (str "Prism is reading " (:title th) "…"))))
     (compose-and-send-frame! true)
     (try
       (harness/assign-thread-async!
         {:title (:title th) :topic (:topic th) :body (thread-copilot-text th) :projects-hint hint
          :reader (let [v (str (or (get-in @*state* [:work :inbox-viewer]) ""))] (if (> (count v) 0) v (current-user-name)))}
         (fn [res]
           (if (:ok res)
             (let [a (wm/assignment-from-copilot (:ok res) (get-in @*state* [:work :projects] []))
                   a (if (> (count (get a "project")) 0) a (merge a (select-keys (by-topic) ["project" "path"])))]
               (finish! a (str "✦ " (get wm/action-label (get a "action") "proposal")
                               (if (> (count (get a "project")) 0) (str " → " (get a "project")) ""))))
             (finish! (when-not quiet? (by-topic)) "Prism unavailable — matched by topic"))))
       (catch e (finish! (when-not quiet? (by-topic)) "Prism unavailable — matched by topic"))))))

(def proposal-parallel 2)

(defn propose-inbox-threads!
  "Have the copilot read the threads waiting on you that it has not read yet,
   two at a time, each at most once per run. Off with LOOMUX_INBOX_PROPOSALS=0."
  []
  (when (and (nil? @*project-scan*)
             (not= (ec.sys/env "LOOM_MUX_INBOX_MOCK") "1")
             (not= (ec.sys/env "LOOMUX_INBOX_PROPOSALS") "0"))
    (let [st @*state*
          busy (count (get-in st [:work :assigning] {}))
          todo (filter (fn [th] (and (= :your-move (:lane th))
                                     (nil? (wm/proposal th))
                                     (not (contains? @*proposal-tries* (str (:id th))))))
                       (:items (wm/inbox-board (inbox-thread-items st) (now-ms) false)))]
      (doseq [th (take (max 0 (- proposal-parallel busy)) todo)]
        (swap! *proposal-tries* conj (str (:id th)))
        (assign-thread-with-copilot! th (fn [_] (propose-inbox-threads!)) true)))))

(defn harness-cmd-with-prompt [harness yolo? prompt]
  (let [[cmd args] (harness-cmd-and-args harness yolo?)]
    (cond
      (or (= harness "claude") (= harness "codex")) [cmd (conj (vec args) prompt)]
      (= harness "gemini") [cmd (into (vec args) ["-i" prompt])]
      :else [cmd args])))

(defn start-thread-session!
  "Start a `harness` session for a thread in its project, seeded with the
   thread, linked to it, and open it. Without a project, the copilot assigns
   one first."
  [th harness]
  (if (= 0 (count (str (:project th))))
    (assign-thread-with-copilot! th (fn [th2]
                                      (if (> (count (str (:project th2))) 0)
                                        (start-thread-session! th2 harness)
                                        (do (set-status-msg! "No project for this thread — press A to pick one")
                                            (compose-and-send-frame! true)))))
    (let [tid (str (:id th))
          a (get @*thread-assign* tid)
          proj (or (first (filter #(= (:name %) (:project th)) (get-in @*state* [:work :projects] []))) {})
          dir (let [d (str (or (get a "path") (:path proj) ""))] (if (> (count d) 0) d (ec.sys/cwd)))
          [cmd args] (harness-cmd-with-prompt harness false (wm/session-prompt th))
          tab (create-tab! (str harness "·" (pad-or-trunc (str (:title th)) 18)) cmd args dir false nil
                           {:project (:project th) :harness harness :yolo false :station-thread tid})]
      (claim-thread! th)
      (stage-tab! (:id tab)))))

(defn set-work-view! [view-kw]
  (let [st @*state*]
    (reset! *state* (-> st
                        (assoc-in [:work :view] view-kw)
                        (assoc-in [:work :jump] nil)
                        (assoc-in [:work :sel] 0)
                        (assoc-in [:work :focus] :rail)
                        (assoc-in [:work :right-scroll] 0)))
    (when (and (= view-kw :inbox) (not (get-in @*state* [:work :messages-loaded?])))
      (refresh-messages!))
    (when (= view-kw :projects)
      (if (get-in @*state* [:work :projects-loaded?]) (rerank-projects!) (refresh-projects!)))
    (when (= view-kw :triage)
      (when-let [staged (work-staged-entry @*state*)]
        (let [m (work-layout-metrics @*state*)]
          (schedule-stage-resize! (:id (:pane staged)) (:stage-rows m) (:stage-cols m) 0))))
    (compose-and-send-frame! true)))

;; ── Jump (g) ────────────────────────────────────────────────────────────────
;; g folds the current Work list into hints (see work_model.ec jump-hints):
;; each row lights the letter that names it and typing it goes there. A view
;; only says what its rows are called (jump-label); keys, narrowing and the
;; lit letters are the same in every list. Alt+g does it from anywhere,
;; including from inside a session.

(defn jump-label [view it]
  (cond
    (= view :triage) (str (or (:tab-name it) ""))
    (= view :inbox) (str (or (:title it) ""))
    (= view :projects) (str (or (:name it) ""))
    :else (str (or (:name it) (:title it) ""))))

(defn jump-hint-for
  "The hint `it` shows in `view` while a jump is open there, else nil."
  [st view it]
  (when-let [j (get-in st [:work :jump])]
    (when (= (:view j) view)
      (get (:hints j) (work-item-key view it)))))

(defn jump-cell
  "`txt` (already fitted to its cell) for a row while a jump is open:
   {:txt ansi :badge key-or-nil}. The key's letters are lit in place when the
   label shows them; otherwise :badge carries the keys left to type. Rows the
   typed letters ruled out are dimmed."
  [txt hint typed pal fg bold?]
  (let [k (str (:key hint))
        typed (str typed)
        live? (and (some? hint) (starts-with? k typed))
        ats (vec (or (:ats hint) []))
        n (count txt)
        in-label? (and live?
                       (every? (fn [i] (let [a (get ats i)]
                                         (and (some? a) (< a n)
                                              (= (String/downcase (subs txt a (+ a 1))) (subs k i (+ i 1))))))
                               (range (count k))))
        done (count typed)
        lit (set (keep (fn [i] (when (>= i done) (get ats i))) (range (count k))))]
    (cond
      (not live?) {:txt (str (ansi-fg (:dim pal)) txt (ansi-fg fg)) :badge nil}
      in-label? {:txt (apply str (map (fn [i]
                                        (let [c (subs txt i (+ i 1))]
                                          (if (contains? lit i)
                                            (str (ansi-fg (:hint pal)) ansi-bold "\u001b[4m" c
                                                 "\u001b[24m" (if bold? "" "\u001b[22m") (ansi-fg fg))
                                            c)))
                                      (range n)))
                 :badge nil}
      :else {:txt txt :badge (subs k done)})))

(defn jump-badge
  "A hint key drawn in a 2-column slot (where a row's status glyph sits)."
  [pal badge bold?]
  (str (ansi-fg (:hint pal)) ansi-bold (pad-or-trunc badge 2) (if bold? "" "\u001b[22m")))

(defn start-jump! []
  (let [st @*state*
        view (get-in st [:work :view])
        items (work-view-items st)]
    (if (empty? items)
      (set-status-msg! "Nothing to jump to")
      (let [hints (wm/jump-hints (mapv #(jump-label view %) items))
            ks (mapv #(work-item-key view %) items)]
        (reset! *state* (assoc-in st [:work :jump]
                                  {:typed "" :view view :order ks
                                   :hints (into {} (map vector ks hints))}))))
    (compose-and-send-frame! true)))

(defn finish-jump!
  "Go to the row keyed `k`: into the session on Triage, onto the row elsewhere."
  [k]
  (let [st (assoc-in @*state* [:work :jump] nil)
        view (get-in st [:work :view])
        items (work-view-items st)
        idx (first (keep-indexed (fn [i it] (when (= (work-item-key view it) k) i)) items))]
    (reset! *state* st)
    (if (nil? idx)
      (do (set-status-msg! "That row is gone") (compose-and-send-frame! true))
      (do (reset! *state* (-> @*state*
                              (assoc-in [:work :sel] idx)
                              (assoc-in [:work :sel-key] k)
                              (assoc-in [:work :sel-key-at] idx)
                              (assoc-in [:work :right-scroll] 0)))
          (if (= view :triage)
            (focus-work-stage!)
            (compose-and-send-frame! true))))))

(defn handle-jump-key! [raw-str]
  (let [j (get-in @*state* [:work :jump])
        cancel! (fn [msg]
                  (swap! *state* assoc-in [:work :jump] nil)
                  (when msg (set-status-msg! msg))
                  (compose-and-send-frame! true))]
    (cond
      (= raw-str "\u001b") (cancel! nil)
      (or (= raw-str "\u007f") (= raw-str "\u0008"))
      (let [t (str (:typed j))]
        (swap! *state* assoc-in [:work :jump :typed] (if (> (count t) 0) (subs t 0 (- (count t) 1)) ""))
        (compose-and-send-frame! true))
      (= (count raw-str) 1)
      (let [typed (str (:typed j) raw-str)
            r (wm/jump-step (mapv #(get (:hints j) %) (:order j)) typed)]
        (cond
          (some? (:hit r)) (finish-jump! (nth (:order j) (:hit r)))
          (some? (:narrow r)) (do (swap! *state* assoc-in [:work :jump :typed] typed)
                                  (compose-and-send-frame! true))
          :else (cancel! (str "No row on " typed))))
      :else (cancel! nil))))

(defn jump-from-anywhere!
  "Alt+g: leave whatever you are in and open a jump over the current Work list."
  []
  (when-let [wt (work-tab @*state*)]
    (when (and (= (:active-tab @*state*) (:id wt)) (= (get-in @*state* [:work :focus]) :stage))
      (focus-work-rail!))
    (activate-tab! (:id wt))
    (swap! *state* assoc :overlay nil)
    (start-jump!)))

(defn open-new-session-in-project!
  "+: the new-session picker, preselecting the project of the session under
   the cursor (the project whose header shows +)."
  [item]
  (let [cwd (str (or (:cwd item) ""))]
    (reset! *state* (assoc @*state* :overlay (new-agent-overlay (if (> (count cwd) 0) {:here-cwd cwd} {}))))
    (compose-and-send-frame! true)))

(defn handle-work-key! [raw-str]
  (try (sync-work-selection!) (catch _ nil))
  (let [st @*state*
        wk (:work st)
        view (:view wk)
        focus (or (:focus wk) :rail)
        ;; Stage focus pins a pane. Typing needs neither rail sorting nor
        ;; thread grouping. A vanished pane must never redirect input.
        pinned (:stage-pane-id wk)
        staged (when (and (= view :triage) (= focus :stage))
                 (if pinned
                   (let [hit (find-pane-by-ref st pinned)]
                     (when (= pinned (:id (:pane hit))) hit))
                   (work-staged-entry st)))]
    (cond
      (and (= view :triage) (= focus :stage) (nil? staged))
      (focus-work-rail!)

      ;; In a session: Esc leaves it, Shift+Esc (or Alt+Esc) sends Esc to it,
      ;; everything else goes straight into the live PTY.
      (and (= view :triage) (= focus :stage) (some? staged))
      (if (= raw-str "\u001b")
        (focus-work-rail!)
        (let [p (:pane staged)]
          (thaw-pane-if-frozen! p)
          (ec.vt/scroll (:vt-id p) :bottom)
          ;; Let the next PTY echo bypass the output throttle once. The
          ;; pane id prevents a background spinner from taking this slot.
          (swap! *work-paint* assoc :echo (:id p))
          (pty-send! (:pty-id p) (if (or (wm/shift-esc? raw-str) (= raw-str "\u001b\u001b")) "\u001b" raw-str))))

      (:filtering? wk)
      (cond
        (= raw-str "\u001b")
        (do (reset! *state* (assoc-in (assoc-in st [:work :filtering?] false) [:work :filter] ""))
            (compose-and-send-frame! true))
        (or (= raw-str "\r") (= raw-str "\n"))
        (do (reset! *state* (assoc-in st [:work :filtering?] false))
            (compose-and-send-frame! true))
        (or (= raw-str "\u007f") (= raw-str "\u0008"))
        (let [f (:filter wk)
              nf (if (> (count f) 0) (subs f 0 (- (count f) 1)) "")]
          (reset! *state* (assoc-in st [:work :filter] nf))
          (compose-and-send-frame! true))
        (= (count raw-str) 1)
        (do (reset! *state* (assoc-in st [:work :filter] (str (:filter wk) raw-str)))
            (compose-and-send-frame! true))
        :else nil)

      (and (> (count raw-str) 1) (not (starts-with? raw-str "\u001b")))
      (loop [idx 0]
        (when (< idx (count raw-str))
          (handle-work-key! (subs raw-str idx (+ idx 1)))
          (recur (+ idx 1))))

      (some? (:jump wk))
      (handle-jump-key! raw-str)

      :else
      (let [items (work-view-items st)
            n (count items)
            sel (if (= n 0) 0 (min (max 0 (or (:sel wk) 0)) (- n 1)))
            cur (when (> n 0) (nth items sel))]
        (cond
          (= raw-str "1") (set-work-view! :triage)
          (= raw-str "2") (set-work-view! :inbox)
          (= raw-str "3") (set-work-view! :projects)
          (= raw-str "g") (start-jump!)
          (and (= raw-str "\u001b") (> (count (or (:filter wk) "")) 0))
          (do (reset! *state* (-> st (assoc-in [:work :filter] "") (assoc-in [:work :sel] 0)))
              (compose-and-send-frame! true))
          (= raw-str "/") (do (reset! *state* (assoc-in st [:work :filtering?] true))
                              (compose-and-send-frame! true))
          (= raw-str "R") (do (refresh-messages!) (refresh-projects!) (compose-and-send-frame! true))
          (and (= view :triage) (= raw-str "[")) (toggle-work-rail!)
          (= raw-str "<") (adjust-rail-width! -3)
          (= raw-str ">") (adjust-rail-width! 3)
          (= raw-str "=") (adjust-rail-width! nil)
          (and (not= view :triage) (or (= raw-str "J") (= raw-str "\u001b[6~") (= raw-str "\u0004")))
          (let [step (if (= raw-str "J") 3 8)]
            (reset! *state* (assoc-in st [:work :right-scroll] (+ (or (:right-scroll wk) 0) step)))
            (compose-and-send-frame! true))
          (and (not= view :triage) (or (= raw-str "K") (= raw-str "\u001b[5~") (= raw-str "\u0015")))
          (let [step (if (= raw-str "K") 3 8)]
            (reset! *state* (assoc-in st [:work :right-scroll] (max 0 (- (or (:right-scroll wk) 0) step))))
            (compose-and-send-frame! true))
          (and (= view :triage) (= raw-str "P"))
          (set-triage-mode! (if (= @*triage-mode* :parked) (or (get-in st [:work :prev-triage-mode]) :project) :parked))
          (and (= view :triage) (= raw-str "o")) (set-triage-mode! :project)
          (and (= view :triage) (= raw-str "s")) (set-triage-mode! :status)
          (or (= raw-str "j") (= raw-str "\u001b[B"))
          (let [next-sel (if (> n 0) (min (- n 1) (+ sel 1)) 0)]
            (reset! *state* (-> st (assoc-in [:work :sel] next-sel) (assoc-in [:work :right-scroll] 0)))
            (when (and (= view :triage) (> n 0))
              (let [next-item (nth items next-sel)
                    m (work-layout-metrics @*state*)]
                (schedule-stage-resize! (:pane-id next-item) (:stage-rows m) (:stage-cols m) 120)))
            (compose-and-send-frame! true))
          (or (= raw-str "k") (= raw-str "\u001b[A"))
          (let [next-sel (max 0 (- sel 1))]
            (reset! *state* (-> st (assoc-in [:work :sel] next-sel) (assoc-in [:work :right-scroll] 0)))
            (when (and (= view :triage) (> n 0))
              (let [next-item (nth items next-sel)
                    m (work-layout-metrics @*state*)]
                (schedule-stage-resize! (:pane-id next-item) (:stage-rows m) (:stage-cols m) 120)))
            (compose-and-send-frame! true))

          ;; Triage actions (supports both actionable notification cards and live agent PTYs)
          (and (= view :triage) (some? cur) (:notif? cur) (= raw-str "\t"))
          (do (let [nxt (cycle-notification-preset! (:id cur))]
                (set-status-msg! (str "Preset: " nxt)))
              (compose-and-send-frame! true))

          (and (= view :triage) (some? cur) (:notif? cur) (or (= raw-str "y") (= raw-str "\r") (= raw-str "\n")))
          (let [r (approve-notification! (:id cur))]
            (set-status-msg! (if (:ok r)
                               (str "✓ Approved: " (:tab-name cur))
                               (str "Approve err: " (:error r))))
            (compose-and-send-frame! true))

          (and (= view :triage) (some? cur) (:notif? cur) (or (= raw-str "n") (= raw-str "x")))
          (do (dismiss-notification! (:id cur))
              (set-status-msg! (str "Declined: " (:tab-name cur)))
              (compose-and-send-frame! true))

          (and (= view :triage) (some? cur) (= raw-str "y"))
          (do (pty-send! (:pty-id cur) "y\r")
              (reset! *state* (-> @*state*
                                  (assoc :status-msg (str "Approved " (:tab-name cur)))
                                  (assoc-in [:work :sel] (min (max 0 (- n 1)) (+ sel 1)))))
              (compose-and-send-frame! true))

          (and (= view :triage) (= raw-str "+"))
          (open-new-session-in-project! cur)

          (and (= view :triage) (some? cur) (= raw-str "n"))
          (do (pty-send! (:pty-id cur) "n\r")
              (reset! *state* (-> @*state*
                                  (assoc :status-msg (str "Rejected " (:tab-name cur)))
                                  (assoc-in [:work :sel] (min (max 0 (- n 1)) (+ sel 1)))))
              (compose-and-send-frame! true))

          (and (= view :triage) (some? cur) (= raw-str "r"))
          (do (reset! *state* (assoc st :overlay {:kind :reply :buf "" :target-pty (:pty-id cur)
                                                  :target-name (:tab-name cur)}))
              (compose-and-send-frame! true))

          (and (= view :triage) (some? cur)
               (or (= raw-str "\r") (= raw-str "\n") (= raw-str "\t") (= raw-str "l") (= raw-str "\u001b[C")))
          (focus-work-stage!)

          ;; p parks a session, or unparks it when it is already parked
          (and (= view :triage) (some? cur) (= raw-str "p"))
          (let [parked? (= (wm/session-status cur) :parked)]
            (set-triage-bucket! (:tab-id cur) (if parked? "active" "parked") (if parked? "" "Parked from TUI"))
            (set-status-msg! (str (if parked? "Unparked " "Parked ") (:tab-name cur)))
            (compose-and-send-frame! true))

          (and (= view :triage) (some? cur) (= raw-str "A"))
          (do (set-triage-bucket! (:tab-id cur) "archived" "")
              (set-status-msg! (str "Archived " (:tab-name cur)))
              (compose-and-send-frame! true))

          (and (= view :triage) (some? cur) (= raw-str "u"))
          (do (set-triage-bucket! (:tab-id cur) "active" "")
              (set-status-msg! (str "Restored " (:tab-name cur) " to Now"))
              (compose-and-send-frame! true))

          ;; Inbox (threads)
          (and (= view :inbox) (= raw-str "t"))
          (do (reset! *state* (-> st (update-in [:work :inbox-triage?] not) (assoc-in [:work :right-scroll] 0)))
              (compose-and-send-frame! true))

          (and (= view :inbox) (= raw-str "\u001b") (:inbox-triage? wk))
          (do (reset! *state* (assoc-in st [:work :inbox-triage?] false))
              (compose-and-send-frame! true))

          (and (= view :inbox) (= raw-str "z"))
          (do (reset! *state* (update-in st [:work :inbox-folded-open?] not))
              (when cur (reselect-thread! (:id cur)))
              (compose-and-send-frame! true))

          (and (= view :inbox) (some? cur) (= raw-str " "))
          (let [tid (:id cur)
                peek (or (:inbox-peek wk) #{})]
            (mark-thread-read! cur)
            (reset! *state* (assoc-in @*state* [:work :inbox-peek] (if (contains? peek tid) (disj peek tid) (conj peek tid))))
            (reselect-thread! tid)
            (compose-and-send-frame! true))

          (and (= view :inbox) (some? cur) (= raw-str "d"))
          (let [p (wm/proposal cur)
                act (:action p)]
            (cond
              (nil? p) (assign-thread-with-copilot! cur nil)
              (= act "agent") (start-thread-session! cur "claude")
              (= act "reply") (open-thread-reply! cur (:reply p))
              :else (do (finish-thread! cur) (compose-and-send-frame! true))))

          (and (= view :inbox) (some? cur) (= raw-str "r"))
          (open-thread-reply! cur "")

          (and (= view :inbox) (some? cur) (= raw-str "S"))
          (if (= :snoozed (:lane cur))
            (do (snooze-thread! cur nil)
                (reselect-thread! (:id cur))
                (set-status-msg! (str "Woke " (:title cur)))
                (compose-and-send-frame! true))
            (do (reset! *state* (assoc @*state* :overlay {:kind :snooze :buf "" :thread-id (:id cur) :title (:title cur)}))
                (compose-and-send-frame! true)))

          (and (= view :inbox) (some? cur) (= raw-str "a"))
          (assign-thread-with-copilot! cur nil)

          (and (= view :inbox) (some? cur) (= raw-str "A"))
          (do (reset! *state* (assoc @*state* :overlay (new-agent-overlay {:thread-id (:id cur)})))
              (compose-and-send-frame! true))

          (and (= view :inbox) (some? cur) (or (= raw-str "\r") (= raw-str "\n")) (seq (:sessions cur)))
          (stage-tab! (:tab-id (first (:sessions cur))))

          (and (= view :inbox) (some? cur) (or (= raw-str "\r") (= raw-str "\n") (= raw-str "s")))
          (start-thread-session! cur "claude")

          (and (= view :inbox) (some? cur) (= raw-str "c"))
          (do (claim-thread! cur)
              (reselect-thread! (:id cur))
              (set-status-msg! (str "Claimed " (:title cur)))
              (compose-and-send-frame! true))

          (and (= view :inbox) (some? cur) (or (= raw-str "x") (= raw-str "e")))
          (do (finish-thread! cur)
              (compose-and-send-frame! true))

          ;; Project spawn matrix
          (and (= view :projects) (some? cur) (= raw-str "a")) (spawn-harness-for-project! cur "agy")
          (and (= view :projects) (some? cur) (= raw-str "c")) (spawn-harness-for-project! cur "claude")
          (and (= view :projects) (some? cur) (= raw-str "x")) (spawn-harness-for-project! cur "codex")
          (and (= view :projects) (some? cur) (= raw-str "G")) (spawn-harness-for-project! cur "gemini")
          (and (= view :projects) (some? cur) (= raw-str "s")) (spawn-harness-for-project! cur "shell")
          (and (= view :projects) (some? cur) (= raw-str "e"))
          (let [docs (project-doc-candidates (:path cur))]
            (if (> (count docs) 0)
              (do (open-peek-overlay! (first docs))
                  (compose-and-send-frame! true))
              (do (set-status-msg! (str "No README/PLAN/ROSTER docs in " (:name cur)))
                  (compose-and-send-frame! true))))

          :else nil)))))

;; ── Overlay Key Handling (REPL, Command Palette, Inline Reply) ───────────────

(defn normalize-arrow-key
  "Arrow keys in every form a terminal sends them: application-cursor mode
  (ESC O A) and an explicit no-modifier CSI (ESC [ 1 ; 1 A) become ESC [ A, so
  overlays match one spelling."
  [raw-str]
  (let [s (str raw-str)
        n (count s)
        last-ch (when (> n 0) (subs s (- n 1) n))
        arrow? (contains? #{"A" "B" "C" "D"} last-ch)]
    (cond
      (and arrow? (= n 3) (starts-with? s "\u001bO")) (str "\u001b[" last-ch)
      (and arrow? (= s (str "\u001b[1;1" last-ch))) (str "\u001b[" last-ch)
      :else s)))

(defn show-job-card! [idx notice]
  (let [data (stellar.core.jobs/job-command [])
        all (:jobs data)
        n (count all)
        i (if (> n 0) (mod (+ n idx) n) 0)
        item (nth all i nil)
        j (when item (stellar.core.jobs/job (:id item)))
        props (:props j)
        lines (if-not j
                [(or (:error data) "No jobs in this agenda.") "n  New paused example    Esc  Close"]
                (into [(str "* " (:title j) "    " (:state j))
                       (str "  Agent          " (get props "AGENT" "claude"))
                       (str "  Runtime        " (get props "RUNTIME" "Local host"))
                       (str "  Parallel limit " (get props "MAX_LIVE" "2") "   Effective " (:limit item))
                       (str "  Active runs    " (:live item))
                       (str "  Publication    " (if (seq (:allowed item)) (join ", " (:allowed item)) "Draft only"))
                       (str "  " (or (:blocked item) notice ""))
                       ""
                       "  j/k  Switch job    +/-  Limit    p  Pause    e  Enable"
                       "  n    New paused example          d  Drafts only (ECVM)"
                       "  u Undo  U Redo   r Refresh  s  Source   Esc  Close"
                       (str "  " (or notice ""))
                       "* Instructions"]
                      (String/split (:body j) "\n")))]
    (swap! *state* assoc :overlay
           {:kind :job-card :buf "" :scroll 0 :idx i :id (:id item)
            :revision (:revision data) :limit (parse-int-safe (get props "MAX_LIVE") 2)
            :path (str "Stellar    Jobs    " (if j (+ 1 i) 0) "/" n)
            :lines (mapv #(String/replace % #"[\x00-\x1f\x7f]" " ") lines)})))

(defn job-card-key! [ov key]
  (let [idx (:idx ov)
        id (:id ov)
        rev (:revision ov)
        op (get {"d" "draft" "u" "undo" "U" "redo" "p" "pause" "e" "enable"} key)
        args (cond op [op id rev]
                   (or (= key "+") (= key "-"))
                   ["limit" id (str (+ (:limit ov) (if (= key "+") 1 -1))) rev])]
    (cond
      (and rev (= key "n"))
      (let [reply (stellar.core.jobs/job-command ["new" (str "example-" (now-ms)) rev])]
        (show-job-card! (if (:ok reply) -1 idx) (if (:ok reply) "Created paused example" (:error reply))))
      (and id args)
      (let [reply (stellar.core.jobs/job-command args)]
        (show-job-card! idx (if (:ok reply) "Saved" (:error reply))))
      (= key "s") (open-peek-overlay! (stellar.core.jobs/jobs-file))
      (= key "r") (show-job-card! idx nil)
      (or (= key "j") (= key "k")) (show-job-card! (+ idx (if (= key "j") 1 -1)) nil)
      (= key "q") (swap! *state* assoc :overlay nil))
    (compose-and-send-frame! true)))

(defn handle-overlay-key! [raw-str-in]
  (let [raw-str (normalize-arrow-key raw-str-in)
        st @*state*
        ov (:overlay st)
        kind (:kind ov)
        list-picker? (or (= kind :buffers) (= kind :columns))
        buf (:buf ov)]
    (cond
      (or (= raw-str "\u001b")
          (and (= kind :buffers) (= raw-str "\u001bb"))
          (and (= kind :columns) (= raw-str "\u001bo"))
          (and (= kind :mobile-qr)
               (or (= raw-str "q") (= raw-str "Q") (= raw-str "\u001bm") (= raw-str "\r") (= raw-str "\n"))))
      (do (reset! *state* (assoc st :overlay nil))
          (compose-and-send-frame! true))

      (= kind :job-card) (job-card-key! ov raw-str)

      (= kind :snooze)
      (when-let [until (wm/snooze-until (now-ms) raw-str)]
        (let [th (first (filter #(= (:id %) (:thread-id ov)) (inbox-thread-items st)))
              lbl (second (first (filter #(= (first %) raw-str) wm/snooze-presets)))]
          (when th (snooze-thread! th until))
          (reset! *state* (assoc @*state* :overlay nil :status-msg (str "Snoozed until " lbl ": " (:title ov))))
          (compose-and-send-frame! true)))

      (or (= raw-str "\u007f") (= raw-str "\u0008"))
      (let [nb (if (> (count buf) 0) (subs buf 0 (- (count buf) 1)) "")]
        (reset! *state* (if list-picker?
                          (-> st (assoc-in [:overlay :buf] nb)
                                 (assoc-in [:overlay :sel] 0)
                                 (assoc-in [:overlay :scroll] 0))
                          (cond-> (assoc-in st [:overlay :buf] nb)
                            (= kind :new-agent) (-> (assoc-in [:overlay :sel] (new-agent-default-sel ov nb))
                                                    (assoc-in [:overlay :cycle] nil)))))
        (compose-and-send-frame! true))

      (and list-picker? (or (= raw-str "\u001b[B") (= raw-str "\u000e") (= raw-str "\t")))
      (let [n (count (overview-items st buf))
            next-sel (if (> n 0) (mod (+ (or (:sel ov) 0) 1) n) 0)]
        (reset! *state* (assoc-in st [:overlay :sel] next-sel))
        (compose-and-send-frame! true))

      (and list-picker? (or (= raw-str "\u001b[A") (= raw-str "\u0010") (= raw-str "\u001b[Z")))
      (let [n (count (overview-items st buf))
            prev-sel (if (> n 0) (mod (+ (or (:sel ov) 0) n -1) n) 0)]
        (reset! *state* (assoc-in st [:overlay :sel] prev-sel))
        (compose-and-send-frame! true))

      (and list-picker? (or (= raw-str "\u001b[6~") (= raw-str "\u0004")))
      (let [n (count (overview-items st buf))
            next-sel (if (> n 0) (min (- n 1) (+ (or (:sel ov) 0) 10)) 0)]
        (reset! *state* (assoc-in st [:overlay :sel] next-sel))
        (compose-and-send-frame! true))

      (and list-picker? (or (= raw-str "\u001b[5~") (= raw-str "\u0015")))
      (let [next-sel (max 0 (- (or (:sel ov) 0) 10))]
        (reset! *state* (assoc-in st [:overlay :sel] next-sel))
        (compose-and-send-frame! true))

      (and (= kind :buffers) (or (= raw-str "\u0018") (= raw-str "\u000b")))
      (let [matches (matching-buffers st buf)
            n (count matches)
            sel (if (= n 0) 0 (min (max 0 (or (:sel ov) 0)) (- n 1)))
            chosen (when (> n 0) (:tab (nth matches sel)))]
        (when (and chosen (not= (:kind chosen) :work))
          (close-tab! (:id chosen))
          (let [st2 @*state*
                m2 (matching-buffers st2 buf)
                n2 (count m2)
                new-sel (if (> n2 0) (min sel (- n2 1)) 0)]
            (reset! *state* (assoc-in st2 [:overlay :sel] new-sel))))
        (compose-and-send-frame! true))

      (and (= kind :new-agent) (or (= raw-str "\t") (= raw-str "\u001b[Z")))
      (do (reset! *state* (assoc st :overlay (new-agent-tab st ov (if (= raw-str "\t") 1 -1))))
          (compose-and-send-frame! true))

      (and (= kind :new-agent) (= raw-str "\u001b[C"))
      (do (reset! *state* (assoc-in st [:overlay :harness-idx] (mod (+ (or (:harness-idx ov) 0) 1) 6)))
          (compose-and-send-frame! true))

      (and (= kind :new-agent) (= raw-str "\u001b[D"))
      (do (reset! *state* (assoc-in st [:overlay :harness-idx] (mod (+ (or (:harness-idx ov) 0) 5) 6)))
          (compose-and-send-frame! true))

      (and (= kind :new-agent) (= raw-str "\u0019"))
      (do (reset! *state* (assoc-in st [:overlay :yolo] (not (boolean (:yolo ov)))))
          (compose-and-send-frame! true))

      (and (= kind :new-agent) (or (= raw-str "\u001b[B") (= raw-str "\u000e")))
      (let [n (count (new-agent-matches st ov buf))]
        (reset! *state* (assoc-in st [:overlay :sel] (if (> n 0) (min (- n 1) (+ (or (:sel ov) -1) 1)) -1)))
        (compose-and-send-frame! true))

      (and (= kind :new-agent) (or (= raw-str "\u001b[A") (= raw-str "\u0010")))
      (do (reset! *state* (assoc-in st [:overlay :sel] (max -1 (- (or (:sel ov) -1) 1))))
          (compose-and-send-frame! true))

      (and (= kind :peek) (or (= raw-str "j") (= raw-str "\u001b[B") (= raw-str "\u000e")))
      (let [mx (max 0 (- (count (or (:lines ov) [])) 10))]
        (reset! *state* (assoc-in st [:overlay :scroll] (min mx (+ (or (:scroll ov) 0) 2))))
        (compose-and-send-frame! true))

      (and (= kind :peek) (or (= raw-str "k") (= raw-str "\u001b[A") (= raw-str "\u0010")))
      (do (reset! *state* (assoc-in st [:overlay :scroll] (max 0 (- (or (:scroll ov) 0) 2))))
          (compose-and-send-frame! true))

      (and (= kind :peek) (= raw-str "q"))
      (do (reset! *state* (assoc st :overlay nil))
          (compose-and-send-frame! true))

      (and (= kind :peek) (= raw-str "r"))
      (do (open-peek-overlay! "ROSTER.ec.org") (compose-and-send-frame! true))

      (and (= kind :peek) (= raw-str "c"))
      (do (open-peek-overlay! (copilot-doc-path)) (compose-and-send-frame! true))

      (and (= kind :share) (not (:editing-scope ov)) (not (:editing-uri ov)) (= raw-str "1"))
      (do (reset! *state* (assoc-in st [:overlay :tab] :mine))
          (compose-and-send-frame! true))

      (and (= kind :share) (not (:editing-scope ov)) (not (:editing-uri ov)) (= raw-str "2"))
      (do (try (refresh-messages!) (catch _ nil))
          (reset! *state* (-> @*state* (assoc-in [:overlay :tab] :peers) (assoc-in [:overlay :sel] 0)))
          (compose-and-send-frame! true))

      (and (= kind :share) (not (:editing-scope ov)) (not (:editing-uri ov)) (= raw-str "\t"))
      (do (reset! *state* (assoc-in st [:overlay :preset-idx] (mod (+ (or (:preset-idx ov) 2) 1) 3)))
          (compose-and-send-frame! true))

      (and (= kind :share) (not (:editing-scope ov)) (not (:editing-uri ov)) (= raw-str "s"))
      (do (reset! *state* (-> st (assoc-in [:overlay :editing-scope] true)
                                 (assoc-in [:overlay :buf] (str (or (:scope ov) "")))))
          (compose-and-send-frame! true))

      (and (= kind :share) (not (:editing-scope ov)) (not (:editing-uri ov)) (= raw-str "p"))
      (do (reset! *state* (-> st (assoc-in [:overlay :tab] :peers)
                                 (assoc-in [:overlay :editing-uri] true)
                                 (assoc-in [:overlay :buf] "")))
          (compose-and-send-frame! true))

      (and (= kind :share) (not (:editing-scope ov)) (not (:editing-uri ov)) (or (= raw-str "\u001b[B") (= raw-str "j") (= raw-str "\u000e")))
      (let [tab-mode (or (:tab ov) :mine)
            n (if (= tab-mode :mine)
                (count (or (:users ov) (discover-workstation-users)))
                (+ (count (extract-inbox-invites (get-in st [:work :messages]))) (count @*peers*)))]
        (reset! *state* (assoc-in st [:overlay :sel] (if (> n 0) (min (- n 1) (+ (or (:sel ov) 0) 1)) 0)))
        (compose-and-send-frame! true))

      (and (= kind :share) (not (:editing-scope ov)) (not (:editing-uri ov)) (or (= raw-str "\u001b[A") (= raw-str "k") (= raw-str "\u0010")))
      (do (reset! *state* (assoc-in st [:overlay :sel] (max 0 (- (or (:sel ov) 0) 1))))
          (compose-and-send-frame! true))

      (and (= kind :share) (not (:editing-scope ov)) (not (:editing-uri ov)) (= raw-str "i"))
      (let [users (or (:users ov) (discover-workstation-users))
            sel (or (:sel ov) 0)
            u (when (and (>= sel 0) (< sel (count users))) (nth users sel))]
        (when u
          (when (nil? (get @*grants* (:user u)))
            (let [presets ["view" "pair" "full"]
                  pr (nth presets (mod (or (:preset-idx ov) 2) 3))]
              (grant-peer! (:user u) {:preset pr :scope (or (:scope ov) "")})))
          (let [r (share-grant-via-inbox! (:user u))]
            (reset! *state* (assoc-in @*state* [:overlay :msg]
                                      (if (:ok r)
                                        (str "✓ Sent invite to @" (:user u) " via Station Inbox!")
                                        (str "Inbox err: " (:error r)))))))
        (compose-and-send-frame! true))

      (and (= kind :share) (not (:editing-scope ov)) (not (:editing-uri ov)) (= raw-str "x"))
      (when (= (or (:tab ov) :mine) :peers)
        (let [invites (extract-inbox-invites (get-in st [:work :messages]))
              combined (into (vec (map #(assoc % :item-kind :invite) invites))
                             (vec (map #(assoc % :item-kind :peer) @*peers*)))
              sel (or (:sel ov) 0)
              it (when (and (>= sel 0) (< sel (count combined))) (nth combined sel))]
          (when (and it (= (:item-kind it) :peer))
            (remove-mesh-peer! (:name it))
            (reset! *state* (assoc-in @*state* [:overlay :msg] (str "Disconnected @" (:name it)))))
          (compose-and-send-frame! true)))

      (and (= kind :share) (not (:editing-scope ov)) (not (:editing-uri ov)) (= raw-str "q"))
      (do (reset! *state* (assoc st :overlay nil))
          (compose-and-send-frame! true))

      (and (= kind :palette) (or (= raw-str "\u001b[B") (= raw-str "\u000e")))
      (let [n (count (matching-commands buf))]
        (reset! *state* (assoc-in st [:overlay :sel] (if (> n 0) (min (- n 1) (+ (or (:sel ov) 0) 1)) 0)))
        (compose-and-send-frame! true))

      (and (= kind :palette) (or (= raw-str "\u001b[A") (= raw-str "\u0010")))
      (do (reset! *state* (assoc-in st [:overlay :sel] (max 0 (- (or (:sel ov) 0) 1))))
          (compose-and-send-frame! true))

      (or (ends-with? raw-str "\r") (ends-with? raw-str "\n"))
      (let [extra (subs raw-str 0 (- (count raw-str) 1))
            full-buf (str buf extra)]
        (cond
          (and (= kind :copilot) (not (starts-with? full-buf "chat ")))
          (let [txt (prism-overlay! full-buf)]
            (swap! *state* assoc :overlay {:kind :copilot :buf "" :result txt})
            (compose-and-send-frame! true))

          (= kind :copilot)
          (do
            (reset! *state* (assoc @*state* :overlay {:kind :copilot :buf "" :result "Thinking via stellar.core.harness..."}))
            (compose-and-send-frame! true)
            (run-mux-copilot-async! (subs full-buf 5)
                                    (fn [txt]
                                      (when (= (get-in @*state* [:overlay :kind]) :copilot)
                                        (reset! *state* (assoc @*state* :overlay {:kind :copilot :buf "" :result txt}))
                                        (compose-and-send-frame! true)))))

          (= kind :repl)
          (let [res (try (str (guarded-eval-string full-buf)) (catch e (str "ERR: " e)))]
            (reset! *state* (assoc @*state* :overlay {:kind :repl :buf "" :result res}))
            (compose-and-send-frame! true))

          (= kind :thread-reply)
          (let [r (send-station-inbox-message! {:reply (:reply-id ov) :thread-id (:thread-id ov)
                                                :topic (:topic ov) :title (:title ov) :text full-buf})]
            (when (:ok r) (swap! *read-threads* assoc (str (:thread-id ov)) (now-ms)) (save-triage-state!))
            (reset! *state* (assoc @*state* :overlay nil
                                   :status-msg (if (:ok r) (str "Replied to " (:title ov)) (str "Reply failed: " (:error r)))))
            (reselect-thread! (:thread-id ov))
            (compose-and-send-frame! true))

          (= kind :reply)
          (do
            (pty-send! (:target-pty ov) (str full-buf "\r"))
            (reset! *state* (assoc @*state* :overlay nil :status-msg (str "Replied to " (:target-name ov))))
            (compose-and-send-frame! true))

          (= kind :new-agent)
          (let [harnesses ["claude" "agy" "codex" "gemini" "opencode" "shell"]
                cur-h (nth harnesses (mod (or (:harness-idx ov) 0) (count harnesses)))
                yolo? (boolean (:yolo ov))
                q (trim full-buf)
                matches (new-agent-matches st ov q)
                sel (or (:sel ov) -1)
                chosen-proj (when (and (>= sel 0) (< sel (count matches))) (nth matches sel))
                target-path (cond
                              (some? chosen-proj) (:path chosen-proj)
                              (> (count q) 0) (new-agent-typed-path ov q)
                              :else (or (:here-cwd ov) (focused-cwd)))
                target-name (if (some? chosen-proj) (:name chosen-proj) (path-basename (expand-tilde target-path)))]
            ;; A partial name must not create a new directory while the
            ;; matching checkout is still being discovered.
            (when (or chosen-proj (new-agent-path-query? q) (get-in st [:work :projects-loaded?]))
              (reset! *state* (assoc @*state* :overlay nil))
              (if (some? (:thread-id ov))
                (let [tid (:thread-id ov)
                      prev (get @*thread-assign* tid)]
                  (assign-thread! tid (merge (or prev {}) {"project" target-name "path" (expand-tilde target-path) "by" "you"}))
                  (when-let [th (first (filter #(= (:id %) tid) (inbox-thread-items @*state*)))]
                    (start-thread-session! th cur-h)))
                (spawn-harness-for-project! {:name target-name :path target-path :yolo yolo?} cur-h))))

          (= kind :share)
          (cond
            (:editing-scope ov)
            (do (reset! *state* (-> @*state*
                                    (assoc-in [:overlay :scope] (trim full-buf))
                                    (assoc-in [:overlay :editing-scope] false)
                                    (assoc-in [:overlay :buf] "")
                                    (assoc-in [:overlay :msg] (str "Scope set to: " (if (> (count (trim full-buf)) 0) (trim full-buf) "All")))))
                (compose-and-send-frame! true))

            (:editing-uri ov)
            (let [r (connect-peer-uri! (trim full-buf))]
              (reset! *state* (-> @*state*
                                  (assoc-in [:overlay :editing-uri] false)
                                  (assoc-in [:overlay :buf] "")
                                  (assoc-in [:overlay :msg] (if (:ok r)
                                                              (str "✓ Connected to @" (get-in r [:peer :name]))
                                                              (str "Connect err: " (:error r))))))
              (compose-and-send-frame! true))

            (= (or (:tab ov) :mine) :mine)
            (let [users (or (:users ov) (discover-workstation-users))
                  sel (or (:sel ov) 0)
                  u (when (and (>= sel 0) (< sel (count users))) (nth users sel))]
              (when u
                (let [uname (:user u)
                      presets ["view" "pair" "full"]
                      pr (nth presets (mod (or (:preset-idx ov) 2) 3))]
                  (if (get @*grants* uname)
                    (do (revoke-peer! uname)
                        (reset! *state* (assoc-in @*state* [:overlay :msg] (str "Revoked access for @" uname))))
                    (let [r (grant-peer! uname {:preset pr :scope (or (:scope ov) "")})]
                      (reset! *state* (assoc-in @*state* [:overlay :msg]
                                                (str "✓ Granted @" uname " (" pr ") · press i to send via Inbox")))))))
              (compose-and-send-frame! true))

            :else
            (let [invites (extract-inbox-invites (get-in st [:work :messages]))
                  combined (into (vec (map #(assoc % :item-kind :invite) invites))
                                 (vec (map #(assoc % :item-kind :peer) @*peers*)))
                  sel (or (:sel ov) 0)
                  it (when (and (>= sel 0) (< sel (count combined))) (nth combined sel))]
              (when (and it (= (:item-kind it) :invite))
                (let [r (connect-peer-uri! (:uri it))]
                  (reset! *state* (assoc-in @*state* [:overlay :msg]
                                            (if (:ok r)
                                              (str "✓ Accepted & connected to @" (:name it))
                                              (str "Accept err: " (:error r)))))))
              (compose-and-send-frame! true)))

          list-picker?
          (let [matches (overview-items st full-buf)
                n (count matches)
                sel (if (= n 0) 0 (min (max 0 (or (:sel ov) 0)) (- n 1)))
                chosen (when (> n 0) (nth matches sel))]
            (when chosen
              (reset! *state* (assoc @*state* :overlay nil))
              (if (= kind :columns)
                (open-overview-column! chosen)
                (focus-tab! (:id (:tab chosen)))))
            (compose-and-send-frame! true))

          (= kind :palette)
          (let [cmds (matching-commands full-buf)
                sel (if (empty? cmds) 0 (min (max 0 (or (:sel ov) 0)) (- (count cmds) 1)))
                chosen (when (> (count cmds) 0) (nth cmds sel))]
            (reset! *state* (assoc @*state* :overlay nil))
            (when (and chosen (:fn chosen))
              (try (invoke-command-fn! (:fn chosen)) (catch e (set-status-msg! (str "ERR: " e)))))
            (compose-and-send-frame! true))))

      :else
      (when (not (starts-with? raw-str "\u001b"))
        (reset! *state* (if (or list-picker? (= kind :palette))
                          (-> st (assoc-in [:overlay :buf] (str buf raw-str))
                                 (assoc-in [:overlay :sel] 0)
                                 (assoc-in [:overlay :scroll] 0))
                          (-> st (assoc-in [:overlay :buf] (str buf raw-str))
                                 (assoc-in [:overlay :sel] (new-agent-default-sel ov (str buf raw-str)))
                                 (assoc-in [:overlay :cycle] nil))))
        (compose-and-send-frame! true)))))

;; ── Input & SGR Mouse Handling ───────────────────────────────────────────────

(defn handle-sgr-mouse! [seq-str]
  (let [last-ch (subs seq-str (- (count seq-str) 1) (count seq-str))
        press? (= last-ch "M")
        inner (subs seq-str 3 (- (count seq-str) 1))
        parts (String/split inner ";")]
    (if (= (count parts) 3)
      (let [btn (parse-int-safe (nth parts 0) 0)
            col (parse-int-safe (nth parts 1) 1)
            row (parse-int-safe (nth parts 2) 1)
            st @*state*
            tab (active-tab-obj st)]
        (cond
          ;; Click on top tab bar (row 1)
          (and (= row 1) press? (= btn 0))
          (let [hit (first (filter #(and (>= col (:start-col %)) (<= col (:end-col %)))
                                   (:tab-hits st)))]
            (when hit
              (case (:id hit)
                "__columns__" (open-columns-overview!)
                "__buffers__" (open-buffers-overlay!)
                (focus-tab! (:id hit)))
              (compose-and-send-frame! true))
            true)

          ;; Native Work tab mouse (row 2 sub-nav, left rail select, right live stage focus/scroll/forward)
          (and tab (= (:kind tab) :work) (>= row 2))
          (let [m (work-layout-metrics st)
                wk (:work st)
                in-rail? (and (not (:collapsed? m)) (<= col (:left-w m)))
                sr (get-in st [:work :stage-rect])
                in-stage? (and (some? sr)
                               (>= row (:top sr))
                               (< row (+ (:top sr) (:rows sr)))
                               (>= col (:left sr))
                               (< col (+ (:left sr) (:cols sr))))]
            (cond
              (and (= row 2) press? (= btn 0))
              (let [hit (first (filter #(and (>= col (:start-col %)) (<= col (:end-col %)))
                                       (get-in st [:work :subnav-hits] [])))]
                (when hit (set-work-view! (:view hit)))
                true)

              ;; Divider drag: start on press at divider-col, live update on drag, commit resize on release
              (and (:dragging-divider? wk) (not press?))
              (do (reset! *state* (assoc-in st [:work :dragging-divider?] false))
                  (when (= (:view wk) :triage)
                    (when-let [staged (work-staged-entry @*state*)]
                      (let [m2 (work-layout-metrics @*state*)]
                        (resize-stage-pane-now! (:id (:pane staged)) (:stage-rows m2) (:stage-cols m2)))))
                  (compose-and-send-frame! true)
                  true)

              (and (:dragging-divider? wk) press? (or (= btn 32) (= btn 0)))
              (let [max-w (max 18 (- (:cols st) 26))
                    nw (max 18 (min max-w (- col 1)))]
                (reset! *state* (assoc-in st [:work :rail-width] nw))
                (compose-and-send-frame! true)
                true)

              (and (not (:collapsed? m)) (>= row 4) press? (= btn 0) (= col (:divider-col m)))
              (do (reset! *state* (assoc-in st [:work :dragging-divider?] true))
                  true)

              ;; Click in left rail -> toggle parked or select item, return focus to rail, immediate stage fit
              (and (>= row 4) in-rail? press? (= btn 0))
              (let [rhit (first (filter #(and (>= row (:start-row %)) (<= row (:end-row %)))
                                        (get-in st [:work :rail-hits] [])))]
                (when rhit
                  (cond
                    (= (:kind rhit) :parked-toggle)
                    (do (set-triage-mode! :parked)
                        (compose-and-send-frame! true))
                    (= (:kind rhit) :inbox-fold)
                    (do (reset! *state* (update-in st [:work :inbox-folded-open?] not))
                        (compose-and-send-frame! true))
                    (= (:kind rhit) :new-in-project)
                    (when (>= col (:min-col rhit))
                      (let [items (work-view-items st)]
                        (open-new-session-in-project! (when-let [i (work-selection-index wk items)] (nth items i)))))
                    :else
                    (let [idx (:idx rhit)]
                      (reset! *state* (-> st
                                          (assoc-in [:work :sel] idx)
                                          (assoc-in [:work :focus] :rail)
                                          (assoc-in [:work :right-scroll] 0)))
                      (when (= (:view wk) :triage)
                        (when-let [staged (work-staged-entry @*state*)]
                          (schedule-stage-resize! (:id (:pane staged)) (:stage-rows m) (:stage-cols m) 0)))
                      (compose-and-send-frame! true))))
                true)

              ;; Wheel over left rail -> move selection
              (and (>= row 4) in-rail? press? (or (= btn 64) (= btn 65)))
              (let [items (work-view-items st)
                    n (count items)
                    cur-sel (or (:sel wk) 0)
                    next-sel (if (= btn 64) (max 0 (- cur-sel 1)) (if (> n 0) (min (- n 1) (+ cur-sel 1)) 0))]
                (reset! *state* (-> st (assoc-in [:work :sel] next-sel) (assoc-in [:work :right-scroll] 0)))
                (when (and (= (:view wk) :triage) (> n 0))
                  (schedule-stage-resize! (:pane-id (nth items next-sel)) (:stage-rows m) (:stage-cols m) 120))
                (compose-and-send-frame! true)
                true)

              ;; Mouse inside live right stage -> focus stage / scroll / forward mouse tracking
              in-stage?
              (when-let [staged (work-staged-entry st)]
                (let [p (:pane staged)]
                  (when (and press? (= btn 0) (not= (or (:focus wk) :rail) :stage))
                    (focus-work-stage!))
                  (cond
                    (:mouse-tracking p)
                    (let [pcol (+ 1 (- col (:left sr)))
                          prow (+ 1 (- row (:top sr)))
                          fwd (str "\u001b[<" btn ";" pcol ";" prow last-ch)]
                      (pty-send! (:pty-id p) fwd))

                    (and (:alt-screen p) press? (or (= btn 64) (= btn 65)))
                    (if (not= (or (:harness p) "shell") "shell")
                      (let [pcol (+ 1 (- col (:left sr)))
                            prow (+ 1 (- row (:top sr)))
                            fwd (str "\u001b[<" btn ";" pcol ";" prow last-ch)]
                        (pty-send! (:pty-id p) fwd))
                      (pty-send! (:pty-id p) (if (= btn 64) "\u001b[A\u001b[A\u001b[A" "\u001b[B\u001b[B\u001b[B")))

                    (and press? (= btn 64))
                    (do (ec.vt/scroll (:vt-id p) -3)
                        (compose-and-send-frame! true))

                    (and press? (= btn 65))
                    (do (ec.vt/scroll (:vt-id p) 3)
                        (compose-and-send-frame! true))))
                true)

              ;; Wheel over right column in Inbox / Projects / Sessions -> scroll wrapped content
              (and (not= (:view wk) :triage) (>= row 4) (>= col (:right-col m)) press? (or (= btn 64) (= btn 65)))
              (let [cur-sc (or (:right-scroll wk) 0)
                    next-sc (if (= btn 64) (max 0 (- cur-sc 3)) (+ cur-sc 3))]
                (reset! *state* (assoc-in st [:work :right-scroll] next-sc))
                (compose-and-send-frame! true)
                true)

              :else true))

          ;; Inside PTY pane area (row >= 2)
          (and tab (not= (:kind tab) :work) (>= row 2))
          (let [clicked (first (filter (fn [p]
                                         (let [r (:rect p)]
                                           (and (>= row (:top r))
                                                (< row (+ (:top r) (:rows r)))
                                                (>= col (:left r))
                                                (< col (+ (:left r) (:cols r))))))
                                       (:panes tab)))]
            (when clicked
              (when (and press? (= btn 0) (not= (:id clicked) (:active-pane tab)))
                (reset! *state*
                  (assoc st :tabs (vec (map #(if (= (:id %) (:id tab))
                                               (assoc % :active-pane (:id clicked))
                                               %)
                                            (:tabs st)))))
                (compose-and-send-frame! true))
              (cond
                (:mouse-tracking clicked)
                (let [r (:rect clicked)
                      pcol (+ 1 (- col (:left r)))
                      prow (+ 1 (- row (:top r)))
                      fwd (str "\u001b[<" btn ";" pcol ";" prow last-ch)]
                  (pty-send! (:pty-id clicked) fwd))

                (and (:alt-screen clicked) press? (or (= btn 64) (= btn 65)))
                (if (not= (or (:harness clicked) "shell") "shell")
                  (let [r (:rect clicked)
                        pcol (+ 1 (- col (:left r)))
                        prow (+ 1 (- row (:top r)))
                        fwd (str "\u001b[<" btn ";" pcol ";" prow last-ch)]
                    (pty-send! (:pty-id clicked) fwd))
                  (pty-send! (:pty-id clicked) (if (= btn 64) "\u001b[A\u001b[A\u001b[A" "\u001b[B\u001b[B\u001b[B")))

                (and press? (= btn 64))
                (do (ec.vt/scroll (:vt-id clicked) -3)
                    (compose-and-send-frame! true))

                (and press? (= btn 65))
                (do (ec.vt/scroll (:vt-id clicked) 3)
                    (compose-and-send-frame! true))))
            true)
          :else false))
      false)))

(defn detach-client! [reason]
  (let [cfd (:client-fd @*state*)]
    (when cfd
      (try (send-json-line! cfd {:type "detached" :reason reason}) (catch _ nil))
      (try (ec.unix/close cfd) (catch _ nil))
      (reset! *state* (assoc @*state* :client-fd nil :client-buf "" :prefix-mode false :overlay nil))
      (emit-hook! :on-client-detach {:reason reason}))))

(defn handle-prefix-key! [ch]
  (reset! *state* (assoc @*state* :prefix-mode false :status-msg nil))
  (let [st @*state*
        tab (active-tab-obj st)
        pane (active-pane-obj tab)]
    (cond
      (= ch "b") (do (open-buffers-overlay!)
                     (compose-and-send-frame! true))
      (= ch "h") (do (reset! *state* (assoc @*state* :overlay {:kind :copilot :buf "" :result "Prism · Try focus mode, light theme, rail 32 or show. Prefix chat for model help."}))
                     (compose-and-send-frame! true))
      (= ch "r") (do (let [r (run-last-copilot-cells!)]
                       (set-status-msg! (str "Prism cells: " (:summary r))))
                     (compose-and-send-frame! true))
      (= ch "f") (do (open-peek-overlay! "ROSTER.ec.org")
                     (compose-and-send-frame! true))
      (= ch ":") (do (reset! *state* (assoc @*state* :overlay {:kind :repl :buf "" :result ""}))
                     (compose-and-send-frame! true))
      (= ch "P") (do (reset! *state* (assoc @*state* :overlay {:kind :palette :buf "" :sel 0}))
                     (compose-and-send-frame! true))
      (= ch "S") (do (reset! *state* (assoc @*state* :overlay {:kind :share :tab :mine :buf "" :sel 0 :preset-idx 2 :scope "" :users (discover-workstation-users)}))
                     (compose-and-send-frame! true))
      (= ch "c") (do (create-tab! nil (default-shell) [] nil true nil nil) (compose-and-send-frame! true))
      (or (= ch "|") (= ch "v")) (do (split-active-tab! :v (default-shell) [] nil) (compose-and-send-frame! true))
      (or (= ch "-") (= ch "s")) (do (split-active-tab! :h (default-shell) [] nil) (compose-and-send-frame! true))
      (or (= ch "o") (= ch "\t"))
      (if (and tab (= (:kind tab) :work) (= (get-in st [:work :view]) :triage))
        (if (= (get-in st [:work :focus]) :stage) (focus-work-rail!) (focus-work-stage!))
        (do (cycle-pane!) (compose-and-send-frame! true)))
      (= ch "z") (if (and tab (= (:kind tab) :work) (= (get-in st [:work :view]) :triage))
                   (toggle-work-rail!)
                   (compose-and-send-frame! true))
      (= ch "x") (do (when (and tab pane) (close-pane! (:id tab) (:id pane))) (compose-and-send-frame! true))
      (= ch "n") (do (cycle-tab! 1) (compose-and-send-frame! true))
      (= ch "p") (do (cycle-tab! -1) (compose-and-send-frame! true))
      (= ch "w") (do (let [wt (or (find-tab-by-ref st "Work") (first (:tabs st)))]
                       (when wt (focus-tab! (:id wt))))
                     (compose-and-send-frame! true))
      (= ch "d") (detach-client! "user-detach")
      (= ch "u") (do (if (some? @*update-available*)
                       (upgrade-loom!)
                       (set-status-msg! "Loom is up to date"))
                     (compose-and-send-frame! true))
      (= ch "\u0007") (when pane (pty-send! (:pty-id pane) "\u0007"))
      :else (compose-and-send-frame! true))))

(defn strip-focus-escapes [s]
  (let [s1 (if (some? (index-of s "\u001b[I")) (join "" (String/split s "\u001b[I")) s)
        s2 (if (some? (index-of s1 "\u001b[O")) (join "" (String/split s1 "\u001b[O")) s1)]
    s2))

(defn in-session? [st]
  (let [tab (active-tab-obj st)]
    (and tab (= (:kind tab) :work)
         (= (get-in st [:work :view]) :triage)
         (= (get-in st [:work :focus]) :stage)
         (nil? (:overlay st)))))

(defn handle-client-input! [in-str]
  (let [had-focus-in? (some? (index-of in-str "\u001b[I"))
        ;; Kitty key reports -> legacy bytes; Shift+Esc only means something
        ;; inside a session, everywhere else it is a plain Esc.
        decoded (wm/decode-keys (strip-focus-escapes in-str))
        raw-str (if (and (wm/shift-esc? decoded) (not (in-session? @*state*))) "\u001b" decoded)]
    (when had-focus-in?
      (compose-and-send-frame! true))
    (when (> (count raw-str) 0)
      (let [st @*state*
            tab (active-tab-obj st)
            pane (active-pane-obj tab)
            custom-cmd-id (get @*keymap* raw-str)]
      (cond
        ;; Active floating overlay (REPL, Command Palette, Inline Reply)
        (some? (:overlay st))
        (handle-overlay-key! raw-str)

        ;; Prefix mode active
        (:prefix-mode st)
        (do
          (handle-prefix-key! (subs raw-str 0 1))
          (when (> (count raw-str) 1)
            (handle-client-input! (subs raw-str 1 (count raw-str)))))

        ;; One or more coalesced SGR mouse sequences
        (starts-with? raw-str "\u001b[<")
        (loop [rem raw-str]
          (when (> (count rem) 3)
            (let [idx-M (index-of rem "M")
                  idx-m (index-of rem "m")
                  end-idx (cond
                            (and (some? idx-M) (>= idx-M 0) (some? idx-m) (>= idx-m 0)) (min idx-M idx-m)
                            (and (some? idx-M) (>= idx-M 0)) idx-M
                            (and (some? idx-m) (>= idx-m 0)) idx-m
                            :else -1)]
              (if (>= end-idx 3)
                (let [one (subs rem 0 (+ end-idx 1))
                      tail (subs rem (+ end-idx 1) (count rem))]
                  (handle-sgr-mouse! one)
                  (when (> (count tail) 0)
                    (if (starts-with? tail "\u001b[<")
                      (recur tail)
                      (handle-client-input! tail))))
                nil))))

        ;; User-bound key in *keymap*
        (and (some? custom-cmd-id) (get-in @*commands* [custom-cmd-id :fn]))
        (do (try (invoke-command-fn! (get-in @*commands* [custom-cmd-id :fn])) (catch _ nil))
            (compose-and-send-frame! true))

        ;; Ctrl+g enters prefix mode (also handles coalesced Ctrl+g + key in one read)
        (starts-with? raw-str "\u0007")
        (if (= (count raw-str) 1)
          (do (reset! *state* (assoc st :prefix-mode true))
              (compose-and-send-frame! false))
          (do (handle-prefix-key! (subs raw-str 1 2))
              (when (> (count raw-str) 2)
                (handle-client-input! (subs raw-str 2 (count raw-str))))))

        (= raw-str "\u001bo")
        (do (open-columns-overview!)
            (compose-and-send-frame! true))

        ;; Alt+b -> Modal Buffer Switcher (full list)
        (= raw-str "\u001bb")
        (do (open-buffers-overlay!)
            (compose-and-send-frame! true))

        ;; Alt+x -> Command Palette
        (= raw-str "\u001bx")
        (do (reset! *state* (assoc st :overlay {:kind :palette :buf "" :sel 0}))
            (compose-and-send-frame! true))

        ;; Alt+g -> jump hints over the Work list, from anywhere (even a session)
        (= raw-str "\u001bg")
        (jump-from-anywhere!)

        ;; Alt+a -> Jump to Work -> Triage Deck
        (= raw-str "\u001ba")
        (let [wt (or (find-tab-by-ref st "Work") (first (:tabs st)))]
          (when wt (focus-tab! (:id wt)))
          (set-work-view! :triage))

        ;; Alt+p -> Cycle project-scoped tab bar
        (= raw-str "\u001bp")
        (do (cycle-project-filter!)
            (compose-and-send-frame! true))

        ;; Alt+s -> Share My Sessions & Connected Peer REPLs modal
        (= raw-str "\u001bs")
        (do (reset! *state* (assoc st :overlay {:kind :share :tab :mine :buf "" :sel 0 :preset-idx 2 :scope "" :users (discover-workstation-users)}))
            (compose-and-send-frame! true))

        ;; Alt+m -> Mobile Android App QR Code & Pairing modal
        (= raw-str "\u001bm")
        (let [u (mobile-connect-url)]
          (reset! *state* (assoc st :overlay {:kind :mobile-qr :buf "" :url u :lines (qr/render-lines u)}))
          (compose-and-send-frame! true))

        ;; Alt+w -> Work tab
        (= raw-str "\u001bw")
        (let [wt (or (find-tab-by-ref st "Work") (first (:tabs st)))]
          (when wt
            (focus-tab! (:id wt))
            (compose-and-send-frame! true)))

        ;; Alt+n -> New Agent in Folder modal
        (= raw-str "\u001bn")
        (do (reset! *state* (assoc @*state* :overlay (new-agent-overlay {})))
            (compose-and-send-frame! true))

        ;; Alt+t -> New shell tab
        (= raw-str "\u001bt")
        (do (create-tab! nil (default-shell) [] nil true nil nil)
            (compose-and-send-frame! true))

        ;; Alt+z -> Zoom / toggle left rail collapse on Work tab
        (and (= raw-str "\u001bz") tab (= (:kind tab) :work) (= (get-in st [:work :view]) :triage))
        (toggle-work-rail!)

        ;; Alt+h / Alt+Left -> leave a session for the rail; on the rail, the
        ;; previous session.
        (or (= raw-str "\u001bh") (= raw-str "\u001b[1;3D"))
        (if (and tab (= (:kind tab) :work) (= (get-in st [:work :focus]) :stage))
          (focus-work-rail!)
          (do (cycle-tab! -1)
              (compose-and-send-frame! true)))

        ;; Alt+l / Alt+Right -> next session
        (or (= raw-str "\u001bl") (= raw-str "\u001b[1;3C"))
        (do (cycle-tab! 1)
            (compose-and-send-frame! true))

        ;; Alt+d -> detach cleanly
        (= raw-str "\u001bd")
        (detach-client! "user-detach")

        ;; Native Work tab handles remaining keys in-process!
        (and tab (= (:kind tab) :work))
        (handle-work-key! raw-str)

        ;; Forward raw bytes straight to active PTY pane
        :else
        (when pane
          (thaw-pane-if-frozen! pane)
          (ec.vt/scroll (:vt-id pane) :bottom)
          (pty-send! (:pty-id pane) raw-str)))))))

;; ── PTY Drain & OSC 133 + Per-Harness State Machine ──────────────────────────

(defn apply-osc-events [pane osc-evs]
  (reduce
    (fn [p ev]
      (emit-hook! :on-osc-event {:pane (:id p) :event ev})
      (let [k (:kind ev)
            payload (str (:payload ev))]
        (cond
          (= k :cmd-exec)     (assoc p :state "working" :exit nil)
          (= k :cmd-done)     (assoc p :state "done" :exit (second (re-find #"^D;([1-9][0-9]*)" payload)))
          (= k :prompt-start) (assoc p :state (if (= (:state p) "working") "done" "idle"))
          (= k :notify)       (assoc p :state "blocked")
          (= k :title)        (if (> (count payload) 0) (assoc p :title payload) p)
          :else p)))
    pane
    osc-evs))


;; ── Unified In-Process Enchant Harness (stellar.core.harness) ─────────────────────────
;; Powers: non-jittery tab titles + 1-line summaries + 1-tap reply chips,
;;         Station thread briefs, and the live Ctrl+g h Prism (.bl.org).

(def *auto-title-meta* (atom {}))

(defn tui-chrome-line? [s]
  (let [t (trim s)]
    (or (= (count t) 0)
        (= t ">")
        (= t "?")
        (starts-with? t "───")
        (starts-with? t "━━━")
        (starts-with? t "═══")
        (starts-with? t "---")
        (starts-with? t "===")
        (starts-with? t "? for shortcuts")
        (starts-with? t "esc to cancel")
        (starts-with? t "└ Tip:"))))

(defn extract-tab-tail [tab]
  (let [p (first (:panes tab))]
    (if (and p (:vt-id p))
      (let [txt (try (ec.vt/format (:vt-id p) "plain" true) (catch _ ""))
            lines (vec (filter #(not (tui-chrome-line? %)) (String/split (str txt) "\n")))
            n (count lines)
            tail-ls (if (> n 24) (subvec lines (- n 24)) lines)
            joined (join "\n" tail-ls)
            jlen (count joined)]
        (if (> jlen 1400) (subs joined (- jlen 1400) jlen) joined))
      "")))

(defn schedule-auto-title! [tab-id force?]
  (let [st @*state*
        tab (first (filter #(= (:id %) tab-id) (:tabs st)))]
    (when (and tab (not= (:kind tab) :work))
      (let [tail (extract-tab-tail tab)
            tlen (count tail)
            now (now-ms)
            prev-meta (get @*auto-title-meta* tab-id)
            last-ms (or (:last-ms prev-meta) 0)
            sig (str tlen ":" (if (> tlen 48) (subs tail (- tlen 48) tlen) tail))
            changed? (not= sig (:sig prev-meta))]
        (when (and (>= tlen 30)
                   (or force?
                       (nil? prev-meta)
                       (and changed? (> (- now last-ms) 1500))))
          (swap! *auto-title-meta* assoc tab-id {:last-ms now :sig sig})
          (when (or force? (not (:manual-name? tab)))
            (let [s @*state*
                  ts2 (mapv (fn [t] (if (= (:id t) tab-id)
                                      (assoc t :anim {:phase :thinking :start now})
                                      t))
                            (:tabs s))]
              (reset! *state* (assoc s :tabs ts2))))
          (harness/triage-pane-async!
            {:prev-title (if force? "" (:name tab))
             :project (:project tab)
             :state (tab-state-summary tab)
             :tail tail}
            (fn [res]
              (if-let [d (:ok res)]
                (let [s @*state*
                      now2 (now-ms)
                      new-t (str (or (:title d) ""))
                      new-sum (str (or (:summary d) ""))
                      new-chips (or (:chips d) [])
                      ts2 (mapv (fn [t]
                                  (if (= (:id t) tab-id)
                                    (let [title (tab-title t new-t)
                                          rename? (and (or force? (not (:manual-name? t)))
                                                       (> (count new-t) 0)
                                                       (not= title (:name t)))]
                                      (cond-> (assoc t :summary new-sum :chips new-chips :anim nil)
                                        rename? (assoc :name title :manual-name? false :anim {:phase :decoding :target title :start now2 :dur 480})))
                                    t))
                                (:tabs s))]
                  (reset! *state* (assoc s :tabs ts2))
                  (compose-and-send-frame! true))
                (let [s @*state*
                      ts2 (mapv (fn [t] (if (= (:id t) tab-id) (assoc t :anim nil) t)) (:tabs s))]
                  (reset! *state* (assoc s :tabs ts2))
                  (emit-hook! :on-triage {:tab-id tab-id :title new-t :summary new-sum :chips new-chips})
                  (compose-and-send-frame! true))))))))))

(defn auto-title-all-tabs! [force?]
  (doseq [t (:tabs @*state*)]
    (when (not= (:kind t) :work)
      (schedule-auto-title! (:id t) force?))))

(defn copilot-doc-path []
  (str (env-or "HOME" "/tmp") "/.local/state/" (env-or "STELLAR_PROFILE" "loom-mux") "/copilot.bl.org"))

(defn mux-copilot-context []
  (let [st @*state*
        tab-lines (map (fn [t]
                         (let [p (first (:panes t))]
                           (str "- " (:id t) " [" (:name t) "] harness=" (or (:harness p) "work")
                                " state=" (tab-state-summary t)
                                " project=" (or (:project t) "")
                                (if (and (:summary t) (> (count (:summary t)) 0))
                                  (str " summary=\"" (:summary t) "\"") ""))))
                       (:tabs st))]
    (str "Open tabs:\n" (join "\n" tab-lines))))

(defn prism-current []
  (let [orders (merge wm/default-triage-order @*triage-order*)]
    {:theme (or (:theme @*state*) "dark")
     :rail (or (get-in @*state* [:work :rail-width]) :auto)
     :projects (if (fn? (:projects orders)) :custom (:projects orders))
     :sessions (if (fn? (:sessions orders)) :custom (:sessions orders))}))

(defn install-display! [prefs]
  (prism/live-values (prism-current) prefs)
  (set-triage-order! (merge @*triage-order* (select-keys (prism/literals prefs) [:projects :sessions])))
  (swap! *state* (fn [st] (-> st (assoc :theme (:theme prefs))
                              (assoc-in [:work :rail-width] (when (int? (:rail prefs)) (:rail prefs))))))
  (when-let [staged (work-staged-entry @*state*)]
    (let [metrics (work-layout-metrics @*state*)]
      (resize-stage-pane-now! (:id (:pane staged)) (:stage-rows metrics) (:stage-cols metrics))))
  prefs)

(defn prism-command! [args]
  (let [reply (prism/dispatch! args (prism-current) install-display!)]
    (when (and (:ok reply) (contains? #{"apply" "undo" "restore"} (first args)))
      (compose-and-send-frame! true))
    reply))

(defn tune!
  "Apply a map of :theme, :rail, :projects or :sessions to this daemon. Use stellar prism save to persist."
  [patch]
  (let [current (prism-current)
        next (prism/live-values current (merge current (prism/validate patch)))]
    (if @prism/journal
      (do (prism/observe! current)
          (prism/apply! :repl next install-display!)
          (compose-and-send-frame! true))
      (install-display! next))
    next))

(defn prism-at
  "Read the workspace known at transaction tx, effective at epoch milliseconds ms."
  [tx ms]
  (:world (prism-command! ["at" (str tx) (str ms)])))

(def *prism-confirm* (atom nil))
(defn prism-overlay! [input]
  (let [s (trim input)
        action (contains? #{"apply" "discard" "save" "undo"} s)
        reply (if action
                (prism-command! [s (or @*prism-confirm* "")])
                (prism-command! (if (= s "show") ["show"] ["ask" s])))]
    (reset! *prism-confirm* (:ticket reply))
    (cond
      (:error reply) (str (:error reply) " Type show to refresh.")
      (:pending reply) (str "Preview · " (get-in reply [:pending :code]) "\nType apply or discard.")
      :else (str (prism/form (:live reply)) "\n" (if (= s "save") "Saved." "Type save to keep or undo to revert.")))))

;; ── Ergonomic Prism & init.ec Helper API ───────────────────────────────────

(defn focus!
  "Focus a tab by id, name, or 1-based index."
  [tab-ref]
  (let [t (find-tab-by-ref @*state* tab-ref)]
    (if t
      (do (focus-tab! (:id t)) (compose-and-send-frame! true) {:ok true :tab (:id t) :name (:name t)})
      {:ok false :error (str "tab not found: " tab-ref)})))

(defn send!
  "Send text (with Enter by default) to a pane or tab by ref."
  ([target text] (send! target text true))
  ([target text enter?]
   (let [hit (or (find-pane-by-ref @*state* target)
                 (when-let [t (find-tab-by-ref @*state* target)]
                   (when-let [p (first (:panes t))] {:tab t :pane p})))]
     (if (and hit (:pane hit))
       (do (thaw-pane-if-frozen! (:pane hit)) (pty-send! (:pty-id (:pane hit)) (if enter? (str text "\r") (str text)))
           {:ok true :pane (:id (:pane hit))})
       {:ok false :error (str "target not found: " target)}))))

(defn broadcast!
  "Send text to every non-work tab matching `project-or-nil` (nil = all agent tabs)."
  ([text] (broadcast! nil text))
  ([project-filter text]
   (let [sent (atom [])]
     (doseq [t (:tabs @*state*)]
       (when (and (not= (:kind t) :work)
                  (or (nil? project-filter) (= project-filter "") (= (:project t) project-filter)))
         (when-let [p (first (:panes t))]
           (pty-send! (:pty-id p) (str text "\r"))
           (swap! sent conj (:id t)))))
     {:ok true :sent @sent})))

(defn rename!
  "Rename a tab by ref."
  [tab-ref new-name]
  (let [t (find-tab-by-ref @*state* tab-ref)]
    (if t
      (let [st @*state*
            new-name (tab-title t new-name)
            ts2 (mapv (fn [x] (if (= (:id x) (:id t)) (assoc x :name new-name :anim nil :manual-name? true) x)) (:tabs st))]
        (reset! *state* (assoc st :tabs ts2))
        (compose-and-send-frame! true)
        {:ok true :tab (:id t) :name (str new-name)})
      {:ok false :error (str "tab not found: " tab-ref)})))

(defn tabs-summary
  "Return a compact vector of live tabs for Prism & init.ec scripts."
  []
  (mapv (fn [t]
          {:id (:id t) :name (:name t) :project (:project t)
           :managed (boolean (:job-id t))
           :state (let [state (tab-state-summary t)]
                    (if (and (contains? #{"done" "idle"} state) (some :exit (:panes t))) "failed" state))
           :exit (some :exit (:panes t)) :summary (or (:summary t) "")})
        (:tabs @*state*)))

(defn notify!
  "Show a status banner in the TUI and emit an :on-watchdog notification event."
  [msg]
  (set-status-msg! (str msg))
  (emit-hook! :on-watchdog {:reason "user-notify" :message (str msg) :ts (now-ms)})
  {:ok true :message (str msg)})

(def mux-copilot-system-prompt
  (str "You are Stellar Prism, a live Enchant Native harness running INSIDE the user's terminal multiplexer. "
       "For display changes prefer (stellar.core/tune! {:rail 32 :sessions :urgency}). Never save changes without an explicit request. "
       "Available in-process helpers you can call inside #+begin_src enchant cells:\n"
       "  (stellar.core/focus! \"tab-id-or-name\")\n"
       "  (stellar.core/send! \"tab-or-pane-id\" \"command\")\n"
       "  (stellar.core/broadcast! nil \"status?\")\n"
       "  (stellar.core/rename! \"t14\" \"new-name\")\n"
       "  (stellar.core/create-tab! \"name\" \"agy\" [\"--yolo\"] \"/path\" true nil nil)\n"
       "  (stellar.core/auto-title-all-tabs! true)\n"
       "  (stellar.core/grep-panes \"pattern\")\n"
       "  (stellar.core/tabs-summary)\n"
       "  (stellar.core/notify! \"message\")\n"
       "  (stellar.core/def-watchdog! :id {:doc \"...\" :when (fn [tab pane] ...) :action (fn [tab pane] ...)})\n"
       "  (stellar.core/def-work-card! :id {:title \"...\" :render (fn [st] \"...\")})\n"
       "Answer concisely in 1-2 sentences and include an enchant cell whenever action is requested."))

(defn run-last-copilot-cells! []
  (let [cells @*copilot-last-cells*]
    (if (= (count cells) 0)
      {:ok true :results [] :summary "no pending cells"}
      (let [results (harness/eval-cells! (copilot-doc-path) cells)
            rtxt (join " | " (map #(if (:ok %) (str "⇒ " (:value %)) (str "ERR: " (:error %))) results))]
        (compose-and-send-frame! true)
        {:ok true :results results :summary rtxt}))))

(defn toggle-copilot-yolo! []
  (let [nv (not @*copilot-yolo*)]
    (reset! *copilot-yolo* nv)
    (set-status-msg! (str "Prism YOLO auto-exec: " (if nv "ON" "OFF (confirm with Ctrl+g r)")))
    {:ok true :yolo nv}))

(defn run-mux-copilot-async! [prompt on-done]
  (let [dp (copilot-doc-path)
        yolo? @*copilot-yolo*]
    (try (ec.io.fs/mkdir-p (parent-dir dp)) (catch _ nil))
    (harness/copilot-turn-async!
      {:doc-path dp
       :system-prompt mux-copilot-system-prompt
       :context (mux-copilot-context)
       :task prompt
       :auto-exec? yolo?}
      (fn [res]
        (if (:ok res)
          (let [d (:ok res)
                cells (or (:cells d) [])
                _ (reset! *copilot-last-cells* cells)
                _ (emit-hook! :on-copilot-reply {:prompt prompt :reply (:reply d) :cells cells :results (:results d) :executed? (:executed? d)})
                rtxt (join " | " (map #(if (:ok %) (str "⇒ " (:value %)) (str "ERR: " (:error %))) (:results d)))
                brief (let [p (trim (or (first (String/split (:reply d) "#+begin_src")) (:reply d)))]
                        (cond
                          (> (count rtxt) 0) (str p "\n" rtxt)
                          (and (not yolo?) (> (count cells) 0)) (str p "\n[" (count cells) " cell(s) ready — Ctrl+g r to run]")
                          :else p))]
            (compose-and-send-frame! true)
            (on-done brief))
          (on-done (str "Prism error: " (:error res))))))))

(defn run-mux-copilot-sync! [prompt]
  (let [dp (copilot-doc-path)
        yolo? @*copilot-yolo*]
    (try (ec.io.fs/mkdir-p (parent-dir dp)) (catch _ nil))
    (let [res (harness/copilot-turn-sync!
                {:doc-path dp
                 :system-prompt mux-copilot-system-prompt
                 :context (mux-copilot-context)
                 :task prompt
                 :auto-exec? yolo?})]
      (if (:ok res)
        (let [d (:ok res)
              cells (or (:cells d) [])]
          (reset! *copilot-last-cells* cells)
          (emit-hook! :on-copilot-reply {:prompt prompt :reply (:reply d) :cells cells :results (:results d) :executed? (:executed? d)})
          (compose-and-send-frame! true)
          {:ok true :reply (:reply d) :cells cells :results (:results d) :executed (boolean (:executed? d)) :yolo yolo? :doc_path dp})
        {:ok false :error (str (:error res))}))))

;; ── Proactive Watchdogs (Auto-Triage + Stuck/Blocked Alerts) ─────────────────

(defn register-builtin-watchdogs! []
  (def-watchdog! :auto-triage-on-blocked
    {:doc "Trigger fast stellar.core.harness triage (summary + 1-tap reply chips) when a pane blocks or errors"
     :when (fn [tab pane]
             (let [s (str (or (:state pane) ""))]
               (and (or (= s "blocked") (= s "error") (= s "stuck"))
                    (or (nil? (:summary tab)) (= (count (str (:summary tab))) 0)))))
     :action (fn [tab pane]
               (schedule-auto-title! (:id tab) true)
               (emit-hook! :on-watchdog {:watchdog :auto-triage-on-blocked :tab-id (:id tab) :pane-id (:id pane) :state (:state pane)}))})
  (def-watchdog! :stuck-working-alert
    {:doc "Flag a pane as stuck if working with zero PTY output for >180s"
     :when (fn [tab pane]
             (let [s (str (or (:state pane) ""))
                   last-out (or (:last-output-ms pane) 0)]
               (and (= s "working")
                    (> last-out 0)
                    (> (- (now-ms) last-out) 180000)
                    (not= (:watchdog-reason tab) "stuck"))))
     :action (fn [tab pane]
               (let [st @*state*
                     ts2 (mapv (fn [t] (if (= (:id t) (:id tab)) (assoc t :watchdog-reason "stuck") t)) (:tabs st))]
                 (reset! *state* (assoc st :tabs ts2))
                 (schedule-auto-title! (:id tab) true)
                 (emit-hook! :on-watchdog {:watchdog :stuck-working-alert :tab-id (:id tab) :pane-id (:id pane) :reason "stuck"})))}))

(defn maybe-run-watchdogs! []
  (let [now (now-ms)]
    (when (> (- now @*last-watchdog-ms*) 5000)
      (reset! *last-watchdog-ms* now)
      (when-let [poll (get-in @*providers* [:inbox :poll])]
        (try (when-let [result (poll)] (accept-messages! result))
             (catch e (set-status-msg! (str "Inbox: " e)))))
      ;; The workspace clock must advance even without a single PTY.
      (when (get @*watchdogs* :loom-jobs) (stellar.core.jobs/tick!))
      (let [st @*state*
            wds (vals (dissoc @*watchdogs* :loom-jobs))]
        (when (and st (> (count wds) 0))
          (doseq [tab (:tabs st)]
            (when (not= (:kind tab) :work)
              (doseq [pane (:panes tab)]
                (doseq [wd wds]
                  (try
                    (when (and (:when wd) ((:when wd) tab pane))
                      (when (:action wd) ((:action wd) tab pane)))
                    (catch _ nil)))))))))))

;; ── Session rescue (rescue.ec) ───────────────────────────────────────────────
;; Every few seconds, and whenever a tab closes, record which Claude/Codex
;; conversation runs in which pane. After a crash or restart that killed panes,
;; `Alt+x rescue-sessions` / `loom-mux rescue` reopens them in one go.

(def *rescue-recorded-at* (atom 0))

(defn rescue-panes []
  (vec (mapcat (fn [tab]
                 (when (not= (:kind tab) :work)
                   (map (fn [p] {:pid (:pid p) :cwd (:cwd p) :name (:name tab)
                                 :tab (:id tab) :pane (:id p)})
                        (:panes tab))))
               (:tabs @*state*))))

(defn maybe-record-rescue! [force?]
  (let [now (now-ms)]
    (when (or force? (> (- now @*rescue-recorded-at*) rescue/record-every-ms))
      (reset! *rescue-recorded-at* now)
      (rescue/record! (:session @*state*) @*boot-id* (rescue-panes)))))

(defn rescue-sessions!
  "Reopen lost sessions. OPTS: :dry, :scan minutes, :from archive file.
   Returns {:ok :archive :ts :running :reopened [..] :failed [..]}."
  [opts]
  (let [panes (rescue-panes)
        p (cond
            (some? (:scan opts)) (rescue/scan-transcripts (:scan opts) panes)
            (some? (:from opts)) (rescue/plan-from (:session @*state*) (:from opts) panes)
            :else (rescue/plan (:session @*state*) panes))
        lost (or (:lost p) [])
        row (fn [e] {:harness (:harness e) :id (:id e) :name (:name e) :cwd (:cwd e)})]
    (if (or (:dry opts) (empty? lost))
      {:ok true :dry (boolean (:dry opts)) :archive (:archive p) :ts (:ts p)
       :running (or (:running p) 0) :reopened [] :would (mapv row lost)}
      (let [results (mapv (fn [e]
                            (let [[cmd args] (rescue/resume-argv e)
                                  cwd (if (ec.io.fs/dir? (str (:cwd e))) (:cwd e) (home-dir))
                                  nm (if (> (count (str (:name e))) 0) (:name e) (str (:harness e) "·" (subs (:id e) 0 8)))]
                              (try (create-tab! nm cmd args cwd false nil {}) (assoc (row e) :ok true)
                                   (catch err (assoc (row e) :ok false :error (str err))))))
                          lost)
            failed (filterv #(not (:ok %)) results)]
        (when (and (empty? failed) (some? (:archive p)))
          (rescue/mark-restored! (:session @*state*) (:archive p)))
        {:ok (empty? failed) :archive (:archive p) :ts (:ts p) :running (or (:running p) 0)
         :reopened (filterv :ok results) :failed failed}))))

(defn rescue-palette! []
  (let [r (rescue-sessions! {})
        n (count (:reopened r))]
    (set-status-msg! (cond
                       (seq (:failed r)) (str "Rescue: reopened " n ", " (count (:failed r)) " failed — see `loom-mux rescue -n`")
                       (> n 0) (str "Rescue: reopened " n " lost session" (if (= n 1) "" "s") " in background tabs")
                       :else "Rescue: nothing lost — every recorded session is running (`loom-mux rescue --scan` to search transcripts)"))
    (compose-and-send-frame! true)))

(defn announce-rescue! []
  (let [p (rescue/plan (:session @*state*) (rescue-panes))
        n (count (:lost p))]
    (when (> n 0)
      (set-status-msg! (str n " session" (if (= n 1) "" "s") " lost in the last restart — Alt+x rescue-sessions to reopen")))))

(defn- drain-pty-batch! [ready-set closed-panes scans-left need-paint need-rail changed-tab]
    (let [st @*state*
          active-tid (:active-tab st)
          active-is-work? (= (:kind (active-tab-obj st)) :work)
          stage-pid @*work-stage-pane-id*
          new-tabs
          (vec
            (map
              (fn [tab]
                (if (= (:kind tab) :work)
                  tab
                  (let [new-panes
                        (vec
                          (map
                            (fn [p]
                              (if (contains? ready-set (:pty-id p))
                                (loop [cur p iters 0]
                                  ;; Yield to input between bursts. poll is level-triggered,
                                  ;; so unread bytes wake the next turn immediately.
                                  (if (>= iters 4)
                                    cur
                                    (let [chunk (ec.pty/read (:pty-id cur) 65536)]
                                      (cond
                                        (nil? chunk) cur
                                        (= chunk :eof)
                                        (do (reset! closed-panes (conj @closed-panes {:tab-id (:id tab) :pane-id (:id cur)}))
                                            cur)
                                        :else
                                        (let [fres (ec.vt/feed (:vt-id cur) chunk)]
                                          (doseq [pw (:pty-writes fres)]
                                            (ec.pty/write (:pty-id cur) pw))
                                          (reset! changed-tab (:id tab))
                                          (when (and (= (:id cur) stage-pid) (= stage-pid (:echo @*work-paint*)))
                                            (swap! *work-paint* assoc :echo nil :urgent? true))
                                          ;; On the Work tab only the session on stage is drawn live;
                                          ;; the rail changes when a state does (need-paint below).
                                          (when (or (= (:id tab) active-tid)
                                                    (and active-is-work?
                                                         (or (= (:id cur) stage-pid) (not (:unread tab)))))
                                            (reset! need-paint true))
                                          (when (and active-is-work? (not= (:id cur) stage-pid) (not (:unread tab)))
                                            (reset! need-rail true))
                                          (let [now (now-ms)
                                                p2 (-> cur
                                                       (assoc :alt-screen (:alt-screen fres))
                                                       (assoc :desktop-seq (inc (or (:desktop-seq cur) 0)))
                                                       (assoc :last-activity now)
                                                       (assoc :title (if (> (count (:title fres)) 0) (:title fres) (:title cur)))
                                                       (apply-osc-events (:osc fres)))
                                                ;; Reading the whole screen for every chunk made a dozen agents
                                                ;; with spinners cost most of a core and froze the loop
                                                ;; (2026-12-11 20:23); once per 300ms per pane is plenty, and
                                                ;; maybe-refresh-pane-processes! re-checks every second.
                                                detect? (and (>= (- now (or (:detect-at cur) 0)) 300)
                                                             (or (= (:id cur) stage-pid)
                                                                 (= (:id tab) active-tid)
                                                                 (and (pos? @scans-left)
                                                                      (do (swap! scans-left dec) true))))
                                                p2 (if detect? (assoc p2 :detect-at now) p2)
                                                prompt-st (when detect? (detect-prompt-state p2 (ec.vt/format (:vt-id p2) "plain" true)))
                                                detected (cond
                                                           (not detect?) nil
                                                           (= (:harness p2) "codex")
                                                           (let [tid (when (= (:agent-pid p2) (:codex-pid p2))
                                                                       (:codex-thread p2))]
                                                             (conv/codex-state (when tid (:state (codex-watch/thread tid)))
                                                                               prompt-st (:state p2) false))
                                                           (= prompt-st "blocked") "blocked"
                                                           (= prompt-st "working") "working"
                                                           (= prompt-st "ready")   (resolve-ready-state (:state p2))
                                                           (and (= (:harness p2) "shell")
                                                                (> (count (or (:fg-proc p2) "")) 0))
                                                           "working"
                                                           :else nil)
                                                p3 (if (and detected (not= detected (:state p2)))
                                                     (do (reset! need-paint true)
                                                         (reset! need-rail true)
                                                         (emit-hook! :on-pane-state-change {:pane (:id p2) :from (:state p2) :to detected})
                                                         (assoc p2 :state detected))
                                                     p2)]
                                            (when (and (:alt-screen cur) (not (:alt-screen p3)))
                                              (capture-snapshot! p3 "alt-screen-exit"))
                                            (when (and (not= (:state cur) (:state p3))
                                                       (or (= (:state p3) "done") (= (:state p3) "blocked")))
                                              (capture-snapshot! p3 (:state p3)))
                                            (when (or (and (not= (:state cur) (:state p3))
                                                           (or (= (:state p3) "done") (= (:state p3) "blocked")))
                                                      (nil? (get @*auto-title-meta* (:id tab))))
                                              (schedule-auto-title! (:id tab) false))
                                            (recur p3 (+ iters 1))))))))
                                p))
                            (:panes tab)))]
                    (if (and (= @changed-tab (:id tab)) (not= (:id tab) active-tid))
                      (assoc tab :panes new-panes :unread true)
                      (assoc tab :panes new-panes)))))
              (:tabs st)))]
      (reset! *state* (assoc st :tabs new-tabs))
      (doseq [cp @closed-panes]
        (close-pane! (:tab-id cp) (:pane-id cp)))
      (cond
        (seq @closed-panes) (compose-and-send-frame! true)
        (and @need-paint active-is-work?) (request-work-paint! @need-rail)
        @need-paint (compose-and-send-frame! false))))

(defn drain-ready-ptys! [ready-pty-ids]
  (when (seq ready-pty-ids)
    ;; The native atom table retains cells until disposal. Scope scratch
    ;; cells to one poll batch, including error paths. Tab IDs are unique,
    ;; so a single last-changed ID suffices for the ordered tab walk.
    (let [closed (atom [])
          scans (atom 2)  ;; limit simultaneous background prompt scans
          paint (atom false)
          rail (atom false)
          changed (atom nil)]
      (try
        (drain-pty-batch! (set ready-pty-ids) closed scans paint rail changed)
        (finally
          (ec.atom/dispose! closed)
          (ec.atom/dispose! scans)
          (ec.atom/dispose! paint)
          (ec.atom/dispose! rail)
          (ec.atom/dispose! changed))))))

(def *last-proc-poll-ms* (atom 0))

;; ── Conversations: which conversation each agent pane is in ─────────────────

(defn pane-conversation
  "What the pane's agent reports about itself (stellar.core.conversation), or nil.
   A Codex pane keeps the thread codex-watch matched to it while the same
   Codex process runs."
  [p info]
  (let [pid (:agent-pid info)]
    (cond
      (nil? pid) nil
      (= (:harness info) "claude") (try (conv/claude-conversation pid) (catch _ nil))
      (and (= (:harness info) "codex") (some? (:codex-thread p)) (= pid (:codex-pid p)))
      (let [t (codex-watch/thread (:codex-thread p))]
        {:harness "codex" :pid pid :session (:codex-thread p) :cwd (:cwd t) :via "codex-daemon"
         :report (when (:state t) {:state (:state t) :at (or (:since t) 0)})})
      :else nil)))

(defn flag-duplicate-conversations
  "Mark panes whose conversation is also open in another pane: two agents
   writing one transcript corrupt it."
  [tabs]
  (let [pairs (for [t tabs p (:panes t) :when (:conversation p)] [(:id p) (:session (:conversation p))])
        dups (conv/duplicate-sessions pairs)]
    (mapv (fn [t]
            (assoc t :panes (mapv (fn [p] (assoc p :conversation-dup?
                                                 (contains? dups (:session (:conversation p)))))
                                  (:panes t))))
          tabs)))

(def *codex-activations* (atom []))

(defn bind-codex-activations!
  "Match Codex threads that just turned active to the pane that sent Enter.
   An activation waits up to 5 s for codex-watch to learn the thread's folder."
  []
  (let [now (now-ms)
        acts (into @*codex-activations* (codex-watch/take-activations!))]
    (when (seq acts)
      (let [st @*state*
            panes (vec (for [t (:tabs st) p (:panes t)
                             :when (and (= (:harness p) "codex") (some? (:agent-pid p)))]
                         {:id (:id p) :pid (:agent-pid p) :cwd (conv/proc-cwd (:agent-pid p))
                          :input-at (get @*pane-enter-at* (:pty-id p)) :thread (:codex-thread p)}))
            known? (fn [a] (some? (:cwd (codex-watch/thread (:thread a)))))
            ready (filter known? acts)
            binds (keep (fn [a]
                          (let [tid (:thread a)
                                thread (codex-watch/thread tid)
                                ;; thread/read can identify a subagent after activation.
                                pane-id (when-not (:sub? thread)
                                          (conv/correlate tid (:cwd thread) (:at a) panes))]
                            (when pane-id
                              {:thread tid :pane pane-id :pid (:pid (first (filter #(= pane-id (:id %)) panes)))})))
                        ready)]
        (reset! *codex-activations* (vec (filter #(and (not (known? %)) (< (- now (:at %)) 5000)) acts)))
        (when (seq binds)
          (let [by-pane (into {} (map (fn [b] [(:pane b) b]) binds))
                taken (set (map :thread binds))]
            (reset! *state*
                    (update @*state* :tabs
                            (fn [tabs]
                              (mapv (fn [t]
                                      (assoc t :panes
                                             (mapv (fn [p]
                                                     (if-let [b (get by-pane (:id p))]
                                                       (assoc p :codex-thread (:thread b) :codex-pid (:pid b))
                                                       (if (contains? taken (:codex-thread p))
                                                         (dissoc p :codex-thread :codex-pid)
                                                         p)))
                                                   (:panes t))))
                                    tabs))))
            ;; Show the new binding and state on the next process refresh.
            (reset! *last-proc-poll-ms* 0)))))))

(defn refresh-pane-process [p now]
  (let [info (inspect-pane-proc p)
        live-h (:harness info)
        fg-proc (:fg-proc info)
        fg-cmd (:fg-cmd info)
        cpu-now (:cpu-ticks info)
        age (- now (or (:last-activity p) 0))
        plain (try (ec.vt/format (:vt-id p) "plain" true) (catch _ ""))
        prompt-st (detect-prompt-state (assoc p :harness live-h) plain)
        agent? (not= live-h "shell")
        cur-st (or (:state p) "idle")
        convo (pane-conversation p info)
        reported (when convo (conv/agent-state (:report convo) prompt-st cur-st now))
        next-st
        (cond
          (= live-h "codex") (conv/codex-state (get-in convo [:report :state]) prompt-st cur-st true)
          (some? reported) reported
          (= prompt-st "blocked") "blocked"
          (= prompt-st "working") "working"
          (= prompt-st "ready")   (resolve-ready-state cur-st)
          (and (not agent?) (:fg-active? info)) "working"
          (and (not agent?) (not (:fg-active? info)) (= cur-st "working") (>= age 1500)) "idle"
          (and agent? (= cur-st "working") (>= age 4000)) "done"
          :else cur-st)]
    ;; The freeze target follows the process tree; look it up
    ;; again only when that changes (or every 15 s, for a pid
    ;; file written after its process), not every second per pane.
    (let [fsig [(:agent-pid info) fg-cmd live-h (quot now 15000)]
          ft (if (and (contains? p :freeze-sig) (= fsig (:freeze-sig p)))
               (:freeze-target p)
               (pane-freeze-target p))
          frz? (boolean (and ft (freeze-path-frozen? (:freeze-path ft))))
          disp-fg (if frz? (str "❄ " (if (> (count fg-proc) 0) fg-proc live-h)) fg-proc)]
      (assoc p
             :harness live-h
             :agent-pid (:agent-pid info)
             :conversation convo
             :fg-proc disp-fg
             :fg-cmd fg-cmd
             :cpu-ticks cpu-now
             :freeze-target ft
             :freeze-sig fsig
             :frozen? frz?
             :state (if frz? "frozen" next-st)))))

;; Snapshot positions and IDs, never pane values. Between turns a pane can
;; print, move or close. A moved pane is picked up on the next sweep.
(def *proc-pending* (atom []))

(defn maybe-refresh-pane-processes! []
  (let [tick (ec.lang.time/monotonic :millisecond)]
    (when (and (empty? @*proc-pending*)
               (or (zero? @*last-proc-poll-ms*) (>= (- tick @*last-proc-poll-ms*) 1000)))
      (reset! *last-proc-poll-ms* tick)
      (let [tabs (:tabs @*state*)]
        (reset! *proc-pending*
                (vec (mapcat (fn [i]
                               (map-indexed (fn [j p] [i j (:id p)]) (:panes (nth tabs i))))
                             (range (count tabs)))))))
    (when (seq @*proc-pending*)
      (let [pending @*proc-pending*
            n (dec (count pending))
            [i j id] (nth pending n)
            _ (reset! *proc-pending* (subvec pending 0 n))
            path [:tabs i :panes j]
            p (get-in @*state* path)]
        (when (and p (= (:id p) id))
          (let [next-p (refresh-pane-process p (now-ms))
                changed (or (not= (:harness p) (:harness next-p))
                            (not= (:fg-proc p) (:fg-proc next-p))
                            (not= (:state p) (:state next-p))
                            (not= (get-in p [:conversation :session]) (get-in next-p [:conversation :session]))
                            (not= (boolean (:frozen? p)) (:frozen? next-p)))]
            ;; Cache negative lookups and CPU samples even without a repaint.
            (swap! *state* (fn [st]
                             (let [updated (assoc-in st path next-p)
                                   updated (if (= j 0)
                                             (assoc-in updated [:tabs i :harness] (:harness next-p))
                                             updated)]
                               (if changed (update updated :tabs flag-duplicate-conversations) updated))))
            (when (not= (:state p) (:state next-p))
              (emit-hook! :on-pane-state-change {:pane id :from (:state p) :to (:state next-p)}))
            (when changed
              (if (= :work (:kind (active-tab-obj @*state*)))
                (request-work-paint! true)
                (compose-and-send-frame! false)))))))))

;; ── Built-In Command Registry & User Config Loader (~/.config/loom-mux/init.ec)

;; ── Structured Prompt Templates & Macro Library (Built-In + init.ec) ─────────

(defn render-prompt-template [tpl args-map]
  (reduce (fn [s [k v]]
            (let [pat (str "{{" (name k) "}}")]
              (if (contains? s pat)
                (join (str v) (String/split s pat))
                s)))
          (str (or tpl ""))
          (or args-map {})))

(defn run-prompt!
  "Render and dispatch a registered prompt template to `target` (nil = active pane)."
  ([id] (run-prompt! id nil nil))
  ([id target args-map]
   (let [sid (if (keyword? id) (name id) (str id))
         spec (get @*prompts* sid)]
     (if (nil? spec)
       {:ok false :error (str "prompt not found: " id)}
       (let [text (render-prompt-template (:template spec) args-map)]
         (if (= (:target spec) :copilot)
           (run-mux-copilot-sync! text)
           (let [hit (if (and target (> (count (str target)) 0))
                       (or (find-pane-by-ref @*state* target)
                           (when-let [t (find-tab-by-ref @*state* target)]
                             (when-let [p (first (:panes t))] {:tab t :pane p})))
                       (let [t (active-tab-obj @*state*)]
                         (when (and t (not= (:kind t) :work)) {:tab t :pane (active-pane-obj t)})))]
             (if (and hit (:pane hit))
               (do (pty-send! (:pty-id (:pane hit)) (str text "\r"))
                   {:ok true :id sid :pane_id (:id (:pane hit)) :text text})
               {:ok false :error "no active agent pane"}))))))))

(defn def-prompt!
  "Register a reusable prompt template / macro. Automatically exposed in Alt+x and Mobile quick actions."
  [id spec]
  (let [sid (if (keyword? id) (name id) (str id))
        s (assoc spec :id sid :title (str (or (:title spec) sid)))]
    (reset! *prompts* (assoc @*prompts* sid s))
    (def-command! (str "prompt-" sid)
      {:doc (str "Prompt: " (:title s) (when (:desc s) (str " — " (:desc s))))
       :category (or (:category s) :prompt)
       :fn (fn []
             (let [r (run-prompt! id nil nil)]
               (set-status-msg! (if (:ok r) (str "Sent prompt: " (:title s)) (str "Prompt err: " (:error r))))))})
    id))

(defn register-builtin-prompts! []
  (def-prompt! :continue
    {:title "Continue" :desc "Resume and finish the current step" :category :triage :quick? true
     :template "Continue from where you left off and finish the current step."})
  (def-prompt! :status
    {:title "Status?" :desc "2-line progress, remaining work & blockers" :category :triage :quick? true
     :template "Give a concise 2-line status: what is done, what is left, and any blockers."})
  (def-prompt! :verify
    {:title "Verify" :desc "Run checks/tests and fix failures" :category :ship :quick? true
     :template "Run all relevant checks/tests and fix any failures."})
  (def-prompt! :commit
    {:title "Commit" :desc "Review diff, verify & commit cleanly" :category :ship :quick? true
     :template "Review git diff, verify everything passes, and make a clean commit."})
  (def-prompt! :explain-blocker
    {:title "Blocker?" :desc "Explain blocker + 2 cleanest options" :category :triage :quick? false
     :template "Explain the exact blocker concisely and propose the two cleanest options."})
  (def-prompt! :review-diff
    {:title "Review Diff" :desc "Inspect git diff for bugs & simplifications" :category :review :quick? false
     :template "Review the current git diff for bugs, edge cases, and simplifications."}))

;; ── Simple .ec.org / File Peek Overlay (TUI + Mobile) ────────────────────────

(defn resolve-peek-path [raw-path]
  (let [p (trim (str (or raw-path "")))
        src-dir (parent-dir (or (find-apk-path) (str (ec.sys/cwd) "/loom-mux/Loomux.apk")))
        cands (cond
                (= p "") [(str src-dir "/ROSTER.ec.org") (copilot-doc-path)]
                (starts-with? p "/") [p]
                (starts-with? p "~") [(expand-tilde p)]
                :else [(str (focused-cwd) "/" p)
                       (str src-dir "/" p)
                       (str (ec.sys/cwd) "/loom-mux/" p)])]
    (or (first (filter #(try (ec.io.fs/file? %) (catch _ false)) cands))
        (first cands))))

(defn peek-file [raw-path]
  (let [fp (resolve-peek-path raw-path)]
    (if (not (try (ec.io.fs/file? fp) (catch _ false)))
      {:ok false :path fp :error (str "file not found: " fp)}
      (try
        (let [raw (str (ec.io.fs/read fp))
              clipped (if (> (count raw) 65536) (str (subs raw 0 65536) "\n... [truncated at 64 KB]") raw)
              lines (vec (String/split clipped "\n"))]
          {:ok true :path fp :name (path-basename fp) :lines lines :content clipped})
        (catch e {:ok false :path fp :error (str e)})))))

(defn open-peek-overlay! [raw-path]
  (let [r (peek-file raw-path)]
    (if (:ok r)
      (reset! *state* (assoc @*state* :overlay {:kind :peek :buf "" :path (:path r) :lines (:lines r) :scroll 0}))
      (set-status-msg! (str "Peek: " (:error r))))))

;; ── Native Team Machine & Datom Deep Sync (Pure Enchant, Zero BEAM) ──────────

(defn tm-base-url []
  (or (:team-machine @*providers*) (env-or "TEAM_MACHINE_URL" "")))

(defn tm-http-req [method path body-str]
  (let [u (harness/parse-http-url (str (tm-base-url) path))
        host (:host u)
        port (:port u)
        req-path (if (> (count (:path u)) 0) (:path u) path)
        tok (env-or "TEAM_MACHINE_TOKEN" "")
        ck (env-or "TEAM_MACHINE_COOKIE" "")
        bstr (str (or body-str ""))
        hdr (str method " " req-path " HTTP/1.1\r\nHost: " host ":" port
                 "\r\nAccept: application/json"
                 (when (> (count tok) 0) (str "\r\nAuthorization: Bearer " tok))
                 (when (> (count ck) 0) (str "\r\nCookie: " ck))
                 (when (= method "POST")
                   (str "\r\nContent-Type: application/json\r\nContent-Length: " (ec.str/byte-size bstr)))
                 "\r\nConnection: close\r\n\r\n"
                 (when (= method "POST") bstr))
        fd (when (seq (tm-base-url)) (try (ec.tcp/connect host port) (catch _ nil)))]
    (if (nil? fd)
      {:ok false :error (str "cannot reach Team Machine at " (tm-base-url))}
      (try
        (ec.unix/write fd hdr)
        (let [raw (loop [acc "" tries 0]
                    (if (>= tries 40)
                      acc
                      (let [ev (ec.pty/poll [] [fd] 50)]
                        (if (> (count (:fds ev)) 0)
                          (let [c (ec.unix/read fd 65536)]
                            (cond
                              (or (= c :eof) (= c :closed)) acc
                              (string? c) (recur (str acc c) (+ tries 1))
                              :else (recur acc (+ tries 1))))
                          (recur acc (+ tries 1))))))]
          (try (ec.unix/close fd) (catch _ nil))
          (let [j (harness/extract-http-json raw)
                parsed (when j (try (ec.data.codec.json/decode j) (catch _ nil)))]
            (if (map? parsed) parsed {:ok false :error "non-json response" :raw (subs raw 0 (min 200 (count raw)))})))
        (catch e
          (try (ec.unix/close fd) (catch _ nil))
          {:ok false :error (str e)})))))

(defn tm-health []
  (tm-http-req "GET" "/api/health" ""))

(defn tm-link-tab!
  "Bind a Loomux tab to a Team Machine Place / Task / .ec.org dossier path."
  [tab-ref place task dossier-path]
  (let [t (find-tab-by-ref @*state* tab-ref)]
    (if (nil? t)
      {:ok false :error (str "tab not found: " tab-ref)}
      (let [entry {"place" (str (or place ""))
                   "task" (str (or task ""))
                   "dossier" (str (or dossier-path ""))
                   "linked_at" (now-ms)}]
        (reset! *tm-links* (assoc @*tm-links* (:id t) entry))
        (save-triage-state!)
        {:ok true :tab_id (:id t) :link entry}))))

(defn tm-sync-tab!
  "Sync a tab's live stellar.core.harness summary & state into its linked .ec.org dossier (and Team Machine /api/command when signed in)."
  [tab-ref]
  (let [t (or (when tab-ref (find-tab-by-ref @*state* tab-ref))
              (active-tab-obj @*state*))
        link (when t (get @*tm-links* (:id t)))]
    (if (nil? t)
      {:ok false :error "no active tab"}
      (let [dossier (let [d (when (map? link) (str (or (get link "dossier") "")))]
                      (if (> (count d) 0) (expand-tilde d) (copilot-doc-path)))
            heading (str "sync · " (:name t) " [" (tab-state-summary t) "]")
            body (str ":PROPERTIES:\n:LOOMUX_TAB: " (:id t)
                      "\n:PROJECT: " (or (:project t) "")
                      (when (and (map? link) (> (count (str (get link "place" ""))) 0))
                        (str "\n:TM_PLACE: " (get link "place")))
                      (when (and (map? link) (> (count (str (get link "task" ""))) 0))
                        (str "\n:TM_TASK: " (get link "task")))
                      "\n:END:\n"
                      (or (:summary t) "(no summary yet)"))
            _ (try (ec.io.fs/mkdir-p (parent-dir dossier)) (catch _ nil))
            _ (harness/append-org! dossier heading body)
            api-res (when (and (map? link) (> (count (str (get link "place" ""))) 0))
                      (tm-http-req "POST" "/api/command"
                                   (ec.data.codec.json/encode {:op "comment/create"
                                                    :place (get link "place")
                                                    :task (get link "task")
                                                    :text (str "Loomux [" (:name t) "]: " (or (:summary t) (tab-state-summary t)))})))]
        {:ok true :tab_id (:id t) :dossier dossier :api api-res}))))


;; ============================================================================
;; Phone Peer Node Bridge (Android Enchant Runtime, Datom Sync, Share & MCP)
;; ============================================================================

(def *phone-peer* (atom {:connected false
                         :device ""
                         :version ""
                         :battery -1
                         :datom_count 0
                         :queue_size 0
                         :init_loaded false
                         :last_seen_ms 0}))

(def *phone-requests* (atom []))
(def *phone-results* (atom {}))
(def *phone-seq* (atom 1))

(defn phone-state-dir []
  (str (env-or "HOME" "/tmp") "/.local/state/" (env-or "STELLAR_PROFILE" "loom-mux")))

(defn phone-captures-dir []
  (let [d (str (phone-state-dir) "/phone-captures")]
    (try (ec.io.fs/mkdir-p d) (catch _ nil))
    d))

(defn phone-datoms-path []
  (str (phone-state-dir) "/phone-datoms.json"))

(defn phone-status []
  (let [p @*phone-peer*
        now (now-ms)
        age (if (> (:last_seen_ms p) 0) (- now (:last_seen_ms p)) -1)
        online? (and (>= age 0) (< age 30000))]
    (assoc p :online online? :age_ms age :pending_requests (count @*phone-requests*))))

(defn phone-enqueue-request! [op payload]
  (let [rid (str "pr-" (swap! *phone-seq* inc) "-" (now-ms))
        req {:id rid :op (str op) :payload (or payload {}) :ts (now-ms)}]
    (swap! *phone-requests* conj req)
    rid))

(defn phone-call!
  "Queue a capability-gated tool request to the paired Android phone and wait up to timeout-ms for result."
  ([op payload] (phone-call! op payload 20000))
  ([op payload timeout-ms]
   (let [rid (phone-enqueue-request! op payload)
         deadline (+ (now-ms) (or timeout-ms 20000))]
     (if (= (str op) "notify")
       {:ok true :id rid :queued true :phone (phone-status)}
       (loop []
         (let [res (get @*phone-results* rid)]
           (cond
             (some? res)
             (do (swap! *phone-results* dissoc rid)
                 (assoc res :id rid))
             (>= (now-ms) deadline)
             {:ok false :id rid :error "phone response timeout (make sure Loomux Android is connected)" :phone (phone-status)}
             :else
             (do (ec.sys/sleep-ms 120) (recur)))))))))

(defn phone-notify!
  "Send a high-priority notification / haptic alert to the paired Android phone."
  ([title body] (phone-notify! title body "urgent"))
  ([title body haptic]
   (phone-call! "notify" {:title (str title) :body (str body) :haptic (str (or haptic "urgent"))} 5000)))

(defn phone-ask!
  "Send a biometric/tap approval gate or quick question to the paired Android phone."
  ([title prompt] (phone-ask! title prompt true))
  ([title prompt biometric?]
   (phone-call! "ask" {:title (str title) :prompt (str prompt) :biometric (boolean biometric?)} 25000)))

(defn phone-capture!
  "Request a user-initiated camera photo or image capture from the paired Android phone."
  [reason]
  (phone-call! "capture" {:reason (str (or reason "Capture photo for workstation agent"))} 45000))

(defn phone-eval!
  "Evaluate an Enchant expression directly on the phone's libenchant_android.so runtime."
  [code]
  (phone-call! "eval" {:code (str code)} 12000))

(defn phone-handle-poll [msg]
  (let [now (now-ms)]
    (swap! *phone-peer* assoc
           :connected true
           :device (str (or (get msg "device") (:device @*phone-peer*)))
           :version (str (or (get msg "version") (:version @*phone-peer*)))
           :battery (or (get msg "battery") (:battery @*phone-peer*))
           :datom_count (or (get msg "datom_count") (:datom_count @*phone-peer*))
           :queue_size (or (get msg "queue_size") 0)
           :init_loaded (boolean (get msg "init_loaded"))
           :last_seen_ms now)
    (let [reqs @*phone-requests*]
      (reset! *phone-requests* [])
      {:ok true :requests reqs :server_ms now})))

(defn phone-handle-result [msg]
  (let [rid (str (or (get msg "id") ""))
        b64 (get msg "image_b64")
        saved-path (when (and (string? b64) (> (count b64) 0))
                     (try
                       (let [fname (str (phone-captures-dir) "/" (if (> (count rid) 0) rid (str "cap-" (now-ms))) ".jpg")
                             raw (base64/decode b64)]
                         (ec.io.fs/write fname raw)
                         fname)
                       (catch _ nil)))
        clean (cond-> {:ok (boolean (if (nil? (get msg "ok")) true (get msg "ok")))
                       :result (get msg "result")
                       :approved (get msg "approved")
                       :error (get msg "error")}
                (some? saved-path) (assoc :file_path saved-path))]
    (when (> (count rid) 0)
      (swap! *phone-results* assoc rid clean))
    {:ok true :id rid :file_path saved-path}))

(def *mobile-source* (atom ""))

(defn user-init-path []
  (let [plain (str (config-dir) "/init.ec")
        org (str plain ".org")]
    (env-or "LOOM_MUX_INIT" (if (or (ec.io.fs/file? plain) (not (ec.io.fs/file? org))) plain org))))

(defn mobile-forms! [& forms]
  ;; Only explicitly exported forms go to paired devices.
  (reset! *mobile-source* (join "\n" (map pr-str forms))))

(defn portable-init-ec-source []
  (let [builtin (str ";; Synced from workstation Loomux\n"
                     (join "\n"
                       (map (fn [p]
                              (str "(loomux.mobile/def-prompt! " (pr-str (:id p))
                                   " {:label " (pr-str (or (:title p) (:label p) (:id p)))
                                   " :template " (pr-str (or (:text p) (:template p) ""))
                                   " :submit " (if (nil? (:submit p)) "true" (if (:submit p) "true" "false")) "})"))
                            (vals @*prompts*))))]
    (str builtin "\n" @*mobile-source*)))

(defn handle-datom-pull []
  (let [st @*state*
        tabs (or (:tabs st) [])
        msgs (or (get-in st [:work :messages]) [])
        tx (now-ms)
        s-facts (reduce (fn [acc t]
                          (let [eid (str "session/" (or (:active-pane t) (:id t) ""))]
                            (-> acc
                                (conj {:e eid :a "session/title" :v (str (or (:name t) "")) :t tx :added true})
                                (conj {:e eid :a "session/project" :v (str (or (:project t) "")) :t tx :added true})
                                (conj {:e eid :a "session/summary" :v (str (or (:ai-summary t) "")) :t tx :added true}))))
                        [] tabs)
        m-facts (reduce (fn [acc m]
                          (let [eid (str "inbox/" (or (get m "id") (:id m) ""))]
                            (-> acc
                                (conj {:e eid :a "inbox/from" :v (str (or (get m "sender") (:sender m) "")) :t tx :added true})
                                (conj {:e eid :a "inbox/title" :v (str (or (get m "title") (:title m) "")) :t tx :added true}))))
                        [] (take 40 msgs))]
    {:ok true :tx tx :datoms (into s-facts m-facts)}))

(defn handle-datom-push [msg]
  (let [txs (or (get msg "txs") [])
        prev (try
               (let [raw (ec.io.fs/read (phone-datoms-path))]
                 (if (and (string? raw) (> (count raw) 0))
                   (or (ec.data.codec.json/decode raw) [])
                   []))
               (catch _ []))
        merged (into (vec prev) txs)]
    (try (ec.io.fs/mkdir-p (phone-state-dir)) (catch _ nil))
    (try (ec.io.fs/write (phone-datoms-path) (ec.data.codec.json/encode merged)) (catch _ nil))
    {:ok true :accepted (count txs) :total (count merged)}))

(defn handle-android-share [msg]
  (let [target (str (or (get msg "target") "copilot"))
        text (str (or (get msg "text") ""))
        title (str (or (get msg "title") "Shared from Android"))
        b64 (get msg "image_b64")
        img-path (when (and (string? b64) (> (count b64) 0))
                   (try
                     (let [fname (str (phone-captures-dir) "/share-" (now-ms) ".jpg")]
                       (ec.io.fs/write fname (base64/decode b64))
                       fname)
                     (catch _ nil)))
        payload-text (if img-path
                       (str (if (> (count text) 0) (str text "\n") "") "[Attached image from Android: " img-path "]")
                       text)]
    (cond
      (= target "inbox")
      (assoc (send-station-inbox-message! {:text payload-text :title title}) :routed "inbox" :image_path img-path)

      (= target "team-machine")
      (let [dossier (str (phone-state-dir) "/android-shares.ec.org")
            entry (str "\n* " title " (" (now-ms) ")\n" payload-text "\n")
            prev (try (ec.io.fs/read dossier) (catch _ "#+TITLE: Android Shares\n"))]
        (try (ec.io.fs/write dossier (str (or prev "#+TITLE: Android Shares\n") entry)) (catch _ nil))
        {:ok true :routed "team-machine" :dossier dossier :image_path img-path})

      (starts-with? target "session:")
      (let [tid (subs target 8 (count target))
            st @*state*
            t (or (find-tab-by-ref st tid) (active-tab-obj st))]
        (if t
          (let [pid (:active-pane t)]
            (try (pty-send! (:fd (get (:panes st) pid)) (str payload-text "\r")) (catch _ nil))
            {:ok true :routed (str "session:" (:name t)) :tab_id (:id t) :image_path img-path})
          {:ok false :error "target session not found"}))

      :else
      (let [r (try (copilot-turn! (str "Shared from Android (" title "): " payload-text)) (catch e {:ok false :error (str e)}))]
        {:ok true :routed "copilot" :reply (:reply r) :image_path img-path}))))

(defn register-builtin-commands! []
  (def-command! :columns {:doc "Find a column and open it in the live stage" :key "Alt+o" :category :work
                          :fn (fn [] (open-columns-overview!) (compose-and-send-frame! true))})
  (def-command! :buffers {:doc "Open modal buffer switcher (full list of all tabs)" :key "Alt+b" :category :mux
                          :fn (fn [] (open-buffers-overlay!) (compose-and-send-frame! true))})
  (def-command! :triage {:doc "Jump to Attention / Triage Deck" :key "Alt+a" :category :work
                         :fn #(let [wt (or (find-tab-by-ref @*state* "Work") (first (:tabs @*state*)))]
                                (when wt (focus-tab! (:id wt))) (set-work-view! :triage))})
  (def-command! :inbox {:doc "Open Fast Station Inbox" :key "Work 2" :category :work
                        :fn #(let [wt (or (find-tab-by-ref @*state* "Work") (first (:tabs @*state*)))]
                               (when wt (focus-tab! (:id wt))) (set-work-view! :inbox))})
  (def-command! :projects {:doc "Open Project Constellation" :key "Work 3" :category :work
                           :fn #(let [wt (or (find-tab-by-ref @*state* "Work") (first (:tabs @*state*)))]
                                  (when wt (focus-tab! (:id wt))) (set-work-view! :projects))})
  (def-command! :new-agent {:doc "Open agent (Claude/Agy/Codex/Gemini/OpenCode) in focused folder or project" :key "Alt+n" :category :mux
                            :fn (fn []
                                  (reset! *state* (assoc @*state* :overlay (new-agent-overlay {})))
                                  (compose-and-send-frame! true))})
  (def-command! :job-settings {:doc "Jobs: inspect policy and edit the Org agenda" :category :jobs
                               :fn #(show-job-card! 0 nil)})
  (def-command! :peek-roster {:doc "Peek Loomux Wave 2/3 Roster (.ec.org)" :key "Ctrl+g f" :category :docs
                              :fn (fn [] (open-peek-overlay! "ROSTER.ec.org") (compose-and-send-frame! true))})
  (def-command! :peek-copilot {:doc "Peek live Prism transcript (copilot.bl.org)" :category :docs
                               :fn (fn [] (open-peek-overlay! (copilot-doc-path)) (compose-and-send-frame! true))})
  (def-command! :tm-sync-active {:doc "Sync active tab summary to linked Team Machine .ec.org dossier" :category :tm
                                 :fn (fn []
                                       (let [r (tm-sync-tab! nil)]
                                         (set-status-msg! (if (:ok r) (str "Synced to " (path-basename (:dossier r))) (str "TM sync err: " (:error r))))))})
  (def-command! :new-tab {:doc "Open new shell tab" :key "Alt+t" :category :mux
                          :fn #(create-tab! nil (default-shell) [] nil true nil nil)})
  (def-command! :split-vertical {:doc "Split active tab vertically" :key "Ctrl+g |" :category :mux
                                 :fn #(split-active-tab! :v (default-shell) [] nil)})
  (def-command! :split-horizontal {:doc "Split active tab horizontally" :key "Ctrl+g -" :category :mux
                                   :fn #(split-active-tab! :h (default-shell) [] nil)})
  (def-command! :prism {:doc "Prism · preview workspace changes" :category :config
                         :fn (fn [] (swap! *state* assoc :overlay {:kind :copilot :buf "" :result prism/help-text})
                                    (compose-and-send-frame! true))})
  (def-command! :copilot {:doc "Open in-process Prism (stellar.core.harness)" :key "Ctrl+g h" :category :ai
                          :fn (fn []
                                (swap! *state* assoc :overlay {:kind :copilot :buf "" :result "Prism · Try focus mode, light theme, rail 32 or show. Prefix chat for model help."})
                                (compose-and-send-frame! true))})
  (def-command! :auto-title-tabs {:doc "Auto-name all tabs using fast DeepSeek model" :category :mux
                                  :fn (fn [] (auto-title-all-tabs! true) (set-status-msg! "Auto-naming tabs via DeepSeek..."))})
  (def-command! :share-and-peers {:doc "Share sessions/REPL with teammates & connect to peer sessions" :key "Alt+s" :category :mesh
                                  :fn (fn []
                                        (reset! *state* (assoc @*state* :overlay {:kind :share :tab :mine :buf "" :sel 0 :preset-idx 2 :scope "" :users (discover-workstation-users)}))
                                        (compose-and-send-frame! true))})
  (def-command! :mobile-qr {:doc "Show iOS & Android QR code & pairing link" :key "Alt+m" :category :mobile
                            :fn (fn []
                                  (let [u (mobile-connect-url)]
                                    (swap! *state* assoc :overlay {:kind :mobile-qr :buf "" :url u :lines (qr/render-lines u)})
                                    (compose-and-send-frame! true)))})
  (def-command! :cycle-project-filter {:doc "Filter top tab bar by project" :key "Alt+p" :category :mux
                                       :fn #(cycle-project-filter!)})
  (def-command! :save-layout-default {:doc "Save current layout as 'default'" :key "" :category :layout
                                      :fn #(save-layout! "default")})
  (def-command! :load-layout-default {:doc "Restore saved 'default' layout" :key "" :category :layout
                                      :fn #(load-layout! "default")})
  (def-command! :upgrade-loom {:doc "Load the newly installed loom (panes stay)" :key "Ctrl+g u" :category :mux
                               :fn #(if (some? @*update-available*) (upgrade-loom!) (set-status-msg! "Loom is up to date"))})
  (def-command! :toggle-theme {:doc "Toggle dark / light Loom theme" :key "" :category :ui
                               :fn #(let [s @*state*]
                                      (reset! *state* (assoc s :theme (if (= (:theme s) "light") "dark" "light"))))})
  (def-command! :open-repl {:doc "Open live Lisp-machine REPL overlay" :key "Ctrl+g :" :category :repl
                            :fn #(reset! *state* (assoc @*state* :overlay {:kind :repl :buf "" :result ""}))})
  (def-command! :copilot-run-cells {:doc "Run extracted Enchant cells from last Prism turn" :key "Ctrl+g r" :category :ai
                                    :fn (fn []
                                          (let [r (run-last-copilot-cells!)]
                                            (set-status-msg! (str "Prism cells: " (:summary r)))))})
  (def-command! :copilot-toggle-yolo {:doc "Toggle Prism YOLO auto-exec for Enchant cells" :category :ai
                                      :fn (fn [] (toggle-copilot-yolo!))})
  (def-command! :reload-init {:doc "Hot-reload ~/.config/loom-mux/init.ec" :category :config
                              :fn (fn []
                                    (let [r (reload-init!)]
                                      (set-status-msg! (if (:ok r)
                                                         (str "Reloaded " (:path r))
                                                         (str "init.ec error: " (:error r))))))})
  (def-command! :desktop {:doc "Show this session in a Wayland window" :key "" :category :mux
                          :fn (fn [] (set-status-msg! "waypipe ssh work loom-mux desktop"))})
  (def-command! :desktop-terminal
    {:doc "Open a terminal in the focused session’s desktop" :key "" :category :mux
     :fn (fn []
           (let [st @*state* tab (active-tab-obj st)
                 p (if (= :work (:kind tab)) (:pane (work-staged-entry st)) (active-pane-obj tab))
                 ss (:session st)]
             (set-status-msg!
               (cond
                 (not= "1" (ec.sys/env "LOOMUX_TASK_WINDOWS"))
                 (desktop/open-terminal! (desktop/runtime-dir) (focused-cwd) {:socket (socket-path-for ss) :session ss})
                 (nil? p) "Select a session first"
                 ;; The launcher calls back to this daemon, so let the loop
                 ;; answer it once systemd has started the child.
                 :else
                 (let [r (ec.sys/cmd "systemd-run"
                           ["--user" "--collect" "--quiet"
                            (str "--setenv=LOOM_MUX_SOCKET=" (socket-path-for ss))
                            (str "--setenv=LOOM_MUX_SESSION=" ss)
                            (str "--setenv=PATH=" (ec.sys/env "PATH"))
                            "--" (env-or "LOOM_MUX_BIN" "loom-mux") "desktop" "run" (:id p) "foot"])]
                   (if (= 0 (second r)) (str "Opening terminal in " (:id p)) (first r)))))))})
  (def-command! :rescue-sessions {:doc "Reopen agent sessions lost in the last crash/restart (loom-mux rescue)" :key "" :category :mux
                                  :fn rescue-palette!})
  (def-hook! :on-tab-close :rescue-record (fn [_] (try (maybe-record-rescue! true) (catch _ nil))))
  (def-command! :detach {:doc "Detach client (daemon keeps running)" :key "Alt+d" :category :mux
                         :fn #(detach-client! "user-detach")}))

(defn- evaluate-init! []
  ;; A reload starts from the defaults, so deleting a setting undoes it.
  (reset! *triage-order* {})
  (reset! *mobile-source* "")
  (let [init-path (user-init-path)]
    (if (and (not= "1" (ec.sys/env "STELLAR_CLEAN")) (ec.io.fs/file? init-path))
      (try
        (ec.sys/add-load-path (parent-dir init-path))
        (ec.sys/load-file init-path)
        (reset! *init-status* {:path init-path :loaded? true :error nil :loaded-at (now-ms)})
        {:ok true :path init-path :loaded true}
        (catch e
          (let [err (str e)]
            (reset! *init-status* {:path init-path :loaded? false :error err :loaded-at (now-ms)})
            (when @*state* (reset! *state* (assoc @*state* :status-msg (str "init.ec error: " err))))
            {:ok false :path init-path :error err})))
      (do
        (reset! *init-status* {:path init-path :loaded? false :error nil :loaded-at (now-ms)})
        {:ok true :path init-path :loaded false}))))

(def *config-defaults* (atom nil))
(defn- managed-settings []
  [*commands* *hooks* *detectors* *keymap* *work-views* *work-cards* *watchdogs*
   *prompts* *custom-projects* prism/projects *providers* *mobile-source* *triage-order* harness/*model*
   stellar.core.jobs/*sources* stellar.core.jobs/*agents* stellar.core.jobs/*publishers*
   stellar.core.jobs/*policies* stellar.core.jobs/*trusted-local* stellar.core.jobs/*agenda-file*])

(defn- restore-settings! [cells values]
  (doseq [[cell value] (map vector cells values)] (reset! cell value)))

;; Serialize local ownership changes only. Holding a lock descriptor for the
;; daemon lifetime would let detached workers accidentally inherit it.
(defn- claim-owner! [path takeover?]
  (when (= "1" (ec.sys/env "STELLAR"))
    (ec.io.fs/mkdir-p (parent-dir path))
    (let [script "set -eu
file=$1
me=$2
tries=$3
exec 9>\"$file.lock\"
flock -x 9
identity() {
  [ -r /proc/$1/stat ] || return 1
  read -r line < /proc/$1/stat || return 1
  set -- ${line##*) }
  [ \"$1\" != Z ] || return 1
  echo \"${20}\"
}
if [ -s \"$file\" ]; then
  read -r owner born < \"$file\"
  case $owner in ''|*[!0-9]*) exit 2;; esac
  while [ \"$owner\" != \"$me\" ] && [ \"$(identity \"$owner\" || true)\" = \"$born\" ]; do
    [ \"$tries\" -gt 0 ] || exit 1
    tries=$((tries-1))
    sleep .05
  done
fi
birth=$(identity \"$me\")
echo \"$me $birth\" > \"$file.tmp\"
mv -f \"$file.tmp\" \"$file\""
          result (ec.sys/cmd "sh" ["-c" script "stellar" path (str (ec.sys/pid)) (if takeover? "100" "0")])]
      (when-not (= 0 (second result))
        (throw (str "Cannot claim " path ". Check the running Stellar daemon."))))))

(defn- claim-scheduler! [takeover?]
  (when @stellar.core.jobs/*agenda-file*
    (claim-owner! (str (stellar.core.jobs/state-root) "/scheduler.owner") takeover?)))

(defn load-user-init! [& [receiving?]]
  ;; The event loop cannot observe a half-installed configuration. A failed
  ;; eval restores managed state. External effects in trusted code are its own.
  (let [managed (managed-settings)
        transient [stellar.core.jobs/*doc* stellar.core.jobs/*polls* stellar.core.jobs/*last-poll*
                   stellar.core.jobs/*runs* stellar.core.jobs/*agenda-dirty*]
        cells (into managed transient)
        saved (mapv deref cells)
        agenda @stellar.core.jobs/*agenda-file*]
    (when-not @*config-defaults* (reset! *config-defaults* (mapv deref managed)))
    (restore-settings! managed @*config-defaults*)
    (reset! stellar.core.jobs/*agenda-file* agenda)
    (let [result (evaluate-init!)]
      (when-not (get @*watchdogs* :loom-jobs) (reset! stellar.core.jobs/*agenda-file* nil))
      (let [r (if (and (:ok result) (not receiving?))
                (try (claim-scheduler! false) result
                     (catch e (let [failure {:ok false :error (str e)}]
                                (swap! *init-status* assoc :loaded? false :error (str e))
                                failure)))
                result)]
        (when-not (:ok r) (restore-settings! cells saved))
        r))))

(defn reload-init! []
  (let [result (load-user-init!)]
    (when (and (:ok result) @prism/journal)
      (prism/refresh! (prism-current) install-display!))
    result))

(defn scaffold-init! []
  (let [init-path (user-init-path)
        dir (parent-dir init-path)]
    (try (ec.io.fs/mkdir-p dir) (catch _ nil))
    (if (ec.io.fs/file? init-path)
      {:ok true :path init-path :created false :message "init.ec already exists"}
      (let [tpl (str ";; Personal Stellar configuration. Apply changes with stellar reload-init.\n"
                     "(ns my.init\n  (:require [stellar.workspace :as workspace]\n"
                     "            [stellar.jobs :as jobs]))\n\n"
                     "(workspace/configure! {:triage {:projects :created :sessions :urgency}})\n"
                     "(workspace/command! :hello\n"
                     "  {:doc \"Say hello\" :category :work\n"
                     "   :fn (fn [] (workspace/notify! \"Hello from Stellar\"))})\n\n"
                     ";; See JOBS.md before granting an agenda any permissions.\n"
                     ";; (jobs/install! \"reviews.ec.org\")\n")]
        (ec.io.fs/write init-path (if (ends-with? init-path ".ec.org") (str "#+begin_src ec\n" tpl "#+end_src\n") tpl))
        {:ok true :path init-path :created true :message "Created starter init.ec"}))))

;; ── JSON RPC & Live REPL Dispatch ────────────────────────────────────────────

(defn serialize-tabs [st]
  (vec
    (map-indexed
      (fn [idx t]
        {:id (:id t)
         :index (+ idx 1)
         :name (:name t)
         :kind (name (or (:kind t) :pty))
         :project (:project t)
         :harness (:harness t)
         :active (= (:id t) (:active-tab st))
         :layout (name (or (:layout t) :single))
         :unread (boolean (:unread t))
         :state (tab-state-summary t)
         :herdr_pane (:herdr-pane t)
         :active_pane (:active-pane t)
         :panes (vec (map (fn [p]
                            {:id (:id p)
                             :pid (:pid p)
                             :task_id (:task-id p)
                             :cmd (:cmd p)
                             :cwd (:cwd p)
                             :harness (:harness p)
                             :project (:project p)
                             :title (:title p)
                             :state (:state p)
                             :codex_report (when (= "codex" (:harness p)) (get-in p [:conversation :report :state]))
                             :fg_proc (or (:fg-proc p) "")
                             :fg_cmd (or (:fg-cmd p) "")
                             :alt_screen (boolean (:alt-screen p))
                             :rows (:rows (:rect p))
                             :cols (:cols (:rect p))})
                          (:panes t)))})
      (:tabs st))))

;; ── Desktop sidebar ─────────────────────────────────────────────────────────
;; The Wayland desktop (loom-mux desktop) draws the Work rail natively beside
;; its windows. It reads this model and sends back what the user did; the
;; Work state stays here, so the terminal and the desktop are one rail.

(defn- desktop-tone [group]
  (cond (= group :needs-you) "blocked" (= group :your-move) "blocked"
        (or (= group :running) (= group :active)) "working"
        (string? group) "project"
        :else "muted"))

(defn- desktop-hint [st view it]
  (when-let [h (jump-hint-for st view it)]
    (let [k (str (:key h)) typed (str (get-in st [:work :jump :typed]))]
      (when (starts-with? k typed) (subs k (count typed))))))

(defn- desktop-item [st view it i sel now]
  (let [base {:k "item" :idx i :sel (= i sel) :hint (desktop-hint st view it)}]
    (cond
      (= view :triage)
      (let [st-s (:state (wm/rail-row it))]
        (assoc base :state st-s
               :glyph (:glyph (wm/rail-row it))
               :title (str (:tab-name it)) :sub (triage-row-hint it)
               :age (format-age-short (:last-activity it) now) :unread (boolean (:unread it))
               :project (str (or (:project it) "")) :pane (str (or (:pane-id it) ""))))
      (= view :inbox)
      (let [mark (wm/thread-mark it)]
        (assoc base :state (get {"⚡" "blocked" "◉" "working" "▶" "working" "•" "unread"} mark "idle")
               :glyph (if (= mark " ") "·" mark)
               :who (let [w (str (:who it))] (if (= w "you") "me" (wm/initials w)))
               :title (str (:title it)) :sub (wm/thread-subline it)
               :age (wm/age-short (:updated-ms it) now) :unread (boolean (:unread? it))))
      :else
      (assoc base :state "idle" :glyph "▸"
             :title (str (:name it) (if (> (count (str (:branch it))) 0) (str "  " (:branch it)) ""))
             :sub (str (:path it)) :age ""))))

(defn- desktop-rows [st view items groups fold]
  (let [starts (reduce (fn [m g] (assoc m (:start g) g)) {} (or groups []))
        sel (or (work-selection-index (:work st) items) -1)
        now (now-ms)]
    (loop [i 0 acc []]
      (if (>= i (count items))
        (if fold (conj acc fold) acc)
        (let [g (get starts i)
              acc (if g (conj acc {:k "hdr" :label (str (:label g)) :tone (desktop-tone (:key g))
                                   :here (and (= view :triage) (string? (:key g)))})
                      acc)]
          (recur (+ i 1) (conj acc (desktop-item st view (nth items i) i sel now))))))))

(defn desktop-view-model
  "The Work rail as data for the desktop: every row (the desktop scrolls), the
   view and mode pills, and what the keys do."
  []
  (try (sync-work-selection!) (catch _ nil))
  (let [st @*state*
        wk (:work st)
        view (or (:view wk) :triage)
        part (work-triage-partition st)
        all (:all part)
        summary (wm/rail-summary all)
        blocked-n (:blocked summary)
        board (inbox-board st)
        inbox-n (count (filter #(= :your-move (:lane %)) (:items board)))
        [items groups fold]
        (cond
          (= view :triage)
          [(:visible part) (:groups part)
           (when (and (> (:parked-count part) 0) (= (:mode part) :status))
             {:k "fold" :act "parked" :label (str "▸ PARKED (" (:parked-count part) ")  P revisit")})]
          (= view :inbox)
          (let [ft (wm/fold-text (:folded board))]
            [(:items board) (:groups board)
             (cond (:inbox-folded-open? wk) {:k "fold" :act "inbox-fold" :label "▾ fold quiet, snoozed and handled  z"}
                   (> (count ft) 0) {:k "fold" :act "inbox-fold" :label (str "▸ " ft "  z")}
                   :else nil)])
          :else [(work-view-items st) [] nil])]
    {:ok true
     :session (:session st)
     :view (name view)
     :mode (name (:mode part))
     :parked (:parked-count part)
     :filter (str (or (:filter wk) ""))
     :filtering (boolean (:filtering? wk))
     :jump (= (get-in wk [:jump :view]) view)
     :focus (name (if (= view :triage) (or (:focus wk) :rail) :rail))
     :client (some? (:client-fd st))
     :stage-client (boolean (and (:client-fd st) (:client-stage? st)))
     :nav [{:id "triage" :key "1" :label "Triage" :badge (if (> blocked-n 0) (str "⚡" blocked-n) "")}
           {:id "inbox" :key "2" :label "Inbox" :badge (if (> inbox-n 0) (str inbox-n) "")}
           {:id "projects" :key "3" :label "Projects" :badge ""}]
     :summary (:text summary)
     :rows (desktop-rows st view items groups fold)}))

(defn- desktop-model-reply [rev]
  (let [m (desktop-view-model)
        r (str (ec.io.crypto/term-hash m))]
    (if (= (str rev) r) {:ok true :same true :rev r} (assoc m :rev r))))

(defn desktop-act!
  "Apply one desktop gesture: {act: select|open|view|key|parked|inbox-fold|new,
   idx, view, keys}. Mirrors the terminal rail's mouse handling."
  [msg]
  (let [act (str (get msg "act" ""))
        st @*state*
        wk (:work st)
        view (or (:view wk) :triage)]
    (cond
      (or (= act "select") (= act "open"))
      (let [items (work-view-items st)
            idx (parse-int-safe (get msg "idx") -1)]
        (when (and (>= idx 0) (< idx (count items)))
          (when (= (:focus wk) :stage) (focus-work-rail!))
          (reset! *state* (-> @*state*
                              (assoc-in [:work :sel] idx)
                              (assoc-in [:work :sel-key] (work-item-key view (nth items idx)))
                              (assoc-in [:work :sel-key-at] idx)
                              (assoc-in [:work :focus] :rail)
                              (assoc-in [:work :right-scroll] 0)))
          (when (= act "open") (handle-work-key! "\r"))))
      (= act "view")
      (handle-work-key! (get {"triage" "1" "inbox" "2" "projects" "3"} (str (get msg "view")) "1"))
      (= act "key")
      (let [k (str (get msg "keys" ""))] (when (> (count k) 0) (handle-work-key! k)))
      (= act "parked")
      (set-triage-mode! (if (= @*triage-mode* :parked) (or (get-in st [:work :prev-triage-mode]) :project) :parked))
      (= act "inbox-fold")
      (reset! *state* (update-in st [:work :inbox-folded-open?] not))
      (= act "new")
      (let [items (work-view-items st)]
        (open-new-session-in-project! (when-let [i (work-selection-index wk items)] (nth items i)))))
    (when (not= act "new") (compose-and-send-frame! true))))

;; Read the desktop work model without switching views or moving the TUI cursor.
(defn canvas-board [st]
  (let [tabs (mapv (fn [t] (assoc t :bucket (or (get-in @*triage-buckets* [(:id t) "bucket"]) "active")))
                   (tabs-summary))
        runs (or (:runs (stellar.core.jobs/job-command ["runs"])) [])
        agenda (stellar.core.jobs/job-command ["settings"])
        clean (assoc-in st [:work :filter] "")
        part (work-triage-partition clean)
        threads (:items (inbox-board (assoc-in clean [:work :inbox-folded-open?] true)))]
    (assoc (prism-command! ["show"])
           :instance @*boot-id* :tabs tabs :runs runs
           :active (or (when (= :stage (get-in st [:work :focus]))
                         (get-in (work-staged-entry st) [:tab :id])) (:active-tab st))
           :rail (mapv :tab-id (:visible part))
           :mode (name (:mode part))
           :threads (mapv (fn [th] {:id (:id th) :title (:title th) :who (:who th)
                                    :project (:project th) :lane (name (:lane th))
                                    :updated (:updated-ms th) :sub (wm/thread-subline th)
                                    :sessions (mapv :tab-id (:sessions th))}) threads)
           :projects (mapv (fn [p] {:name (:name p) :branch (:branch p) :path (:path p)})
                           (work-view-items (assoc-in clean [:work :view] :projects)))
           :attention (harness/attention (filterv #(= "active" (:bucket %)) tabs) runs)
           :jobs (:jobs agenda) :agenda (:revision agenda))))

(defn handle-rpc-msg! [fd msg]
  (let [op (str (get msg "op" (get msg "type" "")))
        st @*state*]
    (cond
      (= op "ping")
      (send-json-line! fd {:ok true :pong true :session (:session st) :backend (ec.vt/backend)})

      (= op "attach")
      (let [rows (parse-int-safe (get msg "rows") (:rows st))
            cols (parse-int-safe (get msg "cols") (:cols st))
            theme (get msg "theme")
            focus-work? (boolean (get msg "work"))
            stage? (boolean (get msg "stage"))
            prev-fd (:client-fd st)]
        (when (and prev-fd (not= prev-fd fd))
          (try (send-json-line! prev-fd {:type "detached" :reason "taken-over"}) (catch _ nil))
          (try (ec.unix/close prev-fd) (catch _ nil)))
        (let [s @*state*
              s2 (cond-> (-> s
                             (assoc :client-fd fd)
                             (assoc :client-buf "")
                             (assoc :client-stage? stage?)
                             (update :rpc-fds dissoc fd))
                   (and (string? theme) (> (count theme) 0)) (assoc :theme theme))]
          (reset! *state* s2))
        ;; A new client has a blank screen: its first Work frame is whole.
        (reset! *last-work-frame* nil)
        (reset! *rail-motion* {})
        (when focus-work?
          (let [wt (or (find-tab-by-ref @*state* "Work") (first (:tabs @*state*)))]
            (when wt (focus-tab! (:id wt)))))
        (resize-all-tabs! rows cols)
        (emit-hook! :on-client-attach {:rows rows :cols cols})
        (compose-and-send-frame! true)
        :attached)

      (= op "input")
      (let [b64 (get msg "data" "")]
        (when (and (string? b64) (> (count b64) 0))
          (handle-client-input! (ec.io.crypto/b64-decode b64)))
        :keep)

      (= op "resize")
      (let [rows (parse-int-safe (get msg "rows") (:rows st))
            cols (parse-int-safe (get msg "cols") (:cols st))]
        (resize-all-tabs! rows cols)
        (compose-and-send-frame! true)
        :keep)

      (= op "detach")
      (do (detach-client! "user-detach") :closed)

      (= op "prism")
      (let [args (get msg "args")
            reply (cond
                    (= "projects" (first args)) {:ok true :projects @prism/projects}
                    (= "board" (first args))
                    (let [tabs (tabs-summary)
                          runs (vec (take 30 (:runs (stellar.core.jobs/job-command ["runs"]))))]
                      (assoc (prism-command! ["show"]) :tabs tabs
                             :active (or (when (= :stage (get-in @*state* [:work :focus]))
                                           (get-in (work-staged-entry @*state*) [:tab :id]))
                                         (:active-tab @*state*))
                             :attention (harness/attention tabs runs)
                             :jobs (:jobs (stellar.core.jobs/job-command ["settings"]))
                             :runs runs))
                    :else (prism-command! args))]
        (send-json-line! fd reply)
        :done)

      (= op "jobs")
      (do (send-json-line! fd (stellar.core.jobs/job-command (get msg "args"))) :done)

      (= op "authorize-review")
      (do (send-json-line! fd (stellar.core.jobs/authorize-review! msg)) :done)

      (= op "detach-client")
      (do (detach-client! "user-detach") (send-json-line! fd {:ok true}) :done)

      (= op "doctor")
      (do (send-json-line! fd (loom-doctor))
          :done)

      ;; A task window observes just one PTY. It never takes the TUI client
      ;; slot, changes focus or resizes a terminal owned by that client.
      (= op "desktop-pane")
      (let [id (get msg "target")
            hit (find-pane-by-ref st id)
            p (:pane hit)
            rows (max 2 (min 200 (parse-int-safe (get msg "rows") 24)))
            cols (max 8 (min 400 (parse-int-safe (get msg "cols") 80)))]
        (if (and p (= id (:id p)) (= (get msg "pid") (:pid p)))
          (do
            (when-let [data (get msg "data")]
              (thaw-pane-if-frozen! p)
              (pty-send! (:pty-id p) (ec.io.crypto/b64-decode data)))
            (when-not (:client-fd st)
              (resize-stage-pane-now! id rows cols))
            (let [rect (:rect (:pane (find-pane-by-ref @*state* id)))
                  rev (str (:desktop-seq p) "/" (:rows rect) "/" (:cols rect))]
              (if (= rev (get msg "rev"))
                (send-json-line! fd {:ok true :same true})
                (let [vp (ec.vt/render-viewport (:vt-id p) 1 1 true)]
                  ;; render-viewport consumes dirty rows. Preserve any pending
                  ;; incremental Work stage paint on the real terminal.
                  (when (and (:client-fd st) (= id @*work-stage-pane-id*) (:due? @*work-paint*))
                    (request-work-paint! true))
                  (send-json-line! fd {:ok true :rev rev :ansi (:ansi vp)
                                       :row (:cursor-row vp) :col (:cursor-col vp)
                                       :visible (:cursor-visible vp) :mouse (:mouse-tracking vp)})))))
          (send-json-line! fd {:ok false :error "Pane closed or replaced"}))
        :done)

      (= op "desktop-view")
      (do (send-json-line! fd (desktop-model-reply (get msg "rev")))
          :done)

      (= op "desktop-act")
      (do (desktop-act! msg)
          (send-json-line! fd (desktop-model-reply nil))
          :done)

      (= op "status")
      (do
        (send-json-line! fd {:ok true
                             :session (:session st)
                             :theme (:theme st)
                             :rows (:rows st)
                             :cols (:cols st)
                             :active_tab (:active-tab st)
                             :project_filter (:project-filter st)
                             :client_attached (some? (:client-fd st))
                             :backend (ec.vt/backend)
                             :commands (vec (map #(name (:id %)) (vals @*commands*)))
                             :tabs (serialize-tabs st)})
        :done)

      (= op "tabs")
      (do
        (send-json-line! fd {:ok true :tabs (serialize-tabs st) :active_tab (:active-tab st)
                             :project_filter (:project-filter st)})
        :done)

      (= op "rescue")
      (do
        (send-json-line! fd (if (boolean (get msg "list"))
                              {:ok true
                               :archives (mapv (fn [a] {:file (:file a) :ts (:ts a) :sessions (count (:sessions a))})
                                               (rescue/archives (:session st)))
                               :restored (vec (rescue/restored-files (:session st)))
                               :recording (rescue/current-path (:session st))}
                              (rescue-sessions! {:dry (boolean (get msg "dry"))
                                                 :scan (when (some? (get msg "scan")) (parse-int-safe (get msg "scan") 30))
                                                 :from (get msg "from")})))
        (compose-and-send-frame! true)
        :done)

      (= op "open-columns")
      (do
        (open-columns-overview!)
        (compose-and-send-frame! true)
        (send-json-line! fd {:ok true})
        :done)

      (= op "open-buffers")
      (do
        (open-buffers-overlay!)
        (compose-and-send-frame! true)
        (send-json-line! fd {:ok true})
        :done)

      (or (= op "open-attention") (= op "toggle-work-rail"))
      (let [work (find-tab-by-ref st "Work")]
        (if work
          (do
            (focus-tab! (:id work))
            (when (or (= op "open-attention") (not= (get-in @*state* [:work :view]) :triage))
              (set-work-view! :triage))
            (when (= op "toggle-work-rail")
              (toggle-work-rail!))
            (compose-and-send-frame! true)
            (send-json-line! fd {:ok true}))
          (send-json-line! fd {:ok false :error "Work tab not found"}))
        :done)

      (= op "spawn-project")
      (do
        (spawn-harness-for-project! {:name (get msg "name") :path (get msg "path") :yolo (get msg "yolo")}
                                    (or (get msg "harness") "claude"))
        (send-json-line! fd {:ok true})
        :done)

      (= op "new-tab")
      (let [tname (get msg "name")
            cmd (or (get msg "cmd") (default-shell))
            args (or (get msg "args") [])
            cwd (get msg "cwd")
            herdr-pane (get msg "herdr_pane")
            project (get msg "project")
            harness (get msg "harness")
            focus? (if (nil? (get msg "focus")) true (boolean (get msg "focus")))
            t (create-tab! tname cmd args cwd focus? herdr-pane
                           {:project project :harness harness})]
        (compose-and-send-frame! true)
        (send-json-line! fd {:ok true :instance @*boot-id* :tab {:id (:id t) :name (:name t) :pane_id (:active-pane t) :project (:project t)}})
        :done)

      (= op "prev-tab")
      (do (cycle-tab! -1)
          (compose-and-send-frame! true)
          (send-json-line! fd {:ok true :active_tab (:active-tab @*state*)})
          :done)

      (= op "next-tab")
      (do (cycle-tab! 1)
          (compose-and-send-frame! true)
          (send-json-line! fd {:ok true :active_tab (:active-tab @*state*)})
          :done)

      (= op "focus-tab")
      (let [ref (get msg "tab")
            t (find-tab-by-ref st ref)]
        (if t
          (do (focus-tab! (:id t))
              (compose-and-send-frame! true)
              (send-json-line! fd {:ok true :tab_id (:id t) :name (:name t)}))
          (send-json-line! fd {:ok false :error (str "tab not found: " ref)}))
        :done)

      (= op "canvas-board")
      (do (send-json-line! fd (canvas-board st)) :done)

      (= op "canvas-thread")
      (let [th (first (filter #(= (get msg "id") (:id %)) (inbox-thread-items st)))
            action (get msg "action")]
        (if (and th (= (get msg "updated") (str (:updated-ms th)))
                 (= @*boot-id* (get msg "instance")))
          (cond
            (= action "read") (send-json-line! fd {:ok true :body (:last-body th)})
            (contains? #{"wake" "snooze"} action)
            (do (snooze-thread! th (when (= action "snooze") (+ (now-ms) 3600000)))
                (send-json-line! fd {:ok true}))
            :else (send-json-line! fd {:ok false :error "Unknown thread action."}))
          (send-json-line! fd {:ok false :error "Thread changed. Reopen the inbox."}))
        :done)

      ;; Canvas selections outlive refreshes. Never fall back to a name or
      ;; position if another client already closed the selected session.
      (= op "manage-session")
      (let [id (get msg "tab")
            tab (find-tab st id)
            name (trim (str (or (get msg "name") "")))
            action (get msg "action")]
        (cond
          (or (nil? tab) (not= @*boot-id* (get msg "instance"))
              (not= (:name tab) (get msg "expected")))
          (send-json-line! fd {:ok false :error "Session changed. Refresh and select it again."})
          (= action "focus")
          (do (focus-tab! id) (compose-and-send-frame! true)
              (send-json-line! fd {:ok true :tab_id id}))
          (and (= action "pane") (active-pane-obj tab))
          (send-json-line! fd {:ok true :content (ec.vt/format (:vt-id (active-pane-obj tab)) "plain" false)})
          (or (= :work (:kind tab)) (:job-id tab))
          (send-json-line! fd {:ok false :error "Session changed. Refresh and select it again."})
          (and (= action "line") (= 1 (count (:panes tab)))
               (= (get msg "pane") (:id (active-pane-obj tab)))
               (string? (get msg "line")))
          (let [p (active-pane-obj tab)]
            (thaw-pane-if-frozen! p)
            (pty-send! (:pty-id p) (str (get msg "line") "\r"))
            (send-json-line! fd {:ok true}))
          (contains? #{"parked" "active"} action)
          (send-json-line! fd (set-triage-bucket! id action))
          (= action "close")
          (do (close-tab! id)
              (compose-and-send-frame! true)
              (send-json-line! fd {:ok true :closed id}))
          (and (= action "rename") (> (count name) 0) (<= (count name) 80))
          (let [result (rename! id name)]
            (send-json-line! fd {:ok true :name (:name result)}))
          :else (send-json-line! fd {:ok false :error "Invalid session action or name."}))
        :done)

      (= op "close-tab")
      (let [ref (get msg "tab")
            t (if (or (nil? ref) (= ref "")) (active-tab-obj st) (find-tab-by-ref st ref))]
        (if (and t (not= (:kind t) :work))
          (do (close-tab! (:id t))
              (compose-and-send-frame! true)
              (send-json-line! fd {:ok true :closed (:id t)}))
          (send-json-line! fd {:ok false :error (str "tab not closable or not found: " ref)}))
        :done)

      (= op "auto-rename-tab")
      (let [tref (get msg "tab")
            nm (trim (str (get msg "name" "")))]
        (if (> (count nm) 0)
          (let [s @*state*]
            (reset! *state* (assoc s :tabs
                                   (mapv (fn [t] (if (and (or (= (:id t) tref) (= (:name t) tref))
                                                          (not (:manual-name? t)))
                                                   (let [title (tab-title t nm)]
                                                     (assoc t :name title :anim {:phase :decoding :target title :start (now-ms) :dur 480}))
                                                   t))
                                         (:tabs s))))
            (compose-and-send-frame! true)
            (send-json-line! fd {:ok true :tab tref :name nm}))
          (send-json-line! fd {:ok false :error "empty name"}))
        :done)

      (= op "copilot")
      (do (send-json-line! fd (run-mux-copilot-sync! (str (get msg "prompt" ""))))
          :done)

      (= op "copilot-run")
      (do (send-json-line! fd (run-last-copilot-cells!))
          :done)

      (= op "copilot-toggle-yolo")
      (do (send-json-line! fd (toggle-copilot-yolo!))
          :done)

      (= op "reload-init")
      (do (send-json-line! fd (reload-init!))
          :done)

      (= op "run-prompt")
      (do (send-json-line! fd (run-prompt! (get msg "id") (get msg "target") (get msg "args")))
          :done)

      (= op "peek")
      (do (send-json-line! fd (peek-file (get msg "path")))
          :done)

      (= op "set-triage-bucket")
      (do (send-json-line! fd (set-triage-bucket! (get msg "tab_id") (get msg "bucket") (get msg "note")))
          :done)

      (= op "archive-inbox")
      (do (send-json-line! fd (archive-inbox-msg! (get msg "id") (boolean (get msg "undo"))))
          :done)

      (= op "tm-sync")
      (do (send-json-line! fd (tm-sync-tab! (get msg "tab_id")))
          :done)

      (= op "phone-status")
      (do (send-json-line! fd {:ok true :phone (phone-status)})
          :done)

      (= op "phone-call")
      (do (send-json-line! fd (phone-call! (get msg "phone_op") (get msg "payload") (or (get msg "timeout_ms") 20000)))
          :done)

      (= op "auto-title")
      (do (auto-title-all-tabs! true)
          (send-json-line! fd {:ok true})
          :done)

      (= op "rename-tab")
      (let [ref (get msg "tab")
            new-name (str (get msg "name" ""))
            t (if (or (nil? ref) (= ref "")) (active-tab-obj st) (find-tab-by-ref st ref))]
        (if (and t (> (count new-name) 0))
          (let [result (rename! (:id t) new-name)]
            (send-json-line! fd {:ok true :tab_id (:id t) :name (:name result)}))
          (send-json-line! fd {:ok false :error "invalid tab or name"}))
        :done)

      (= op "split")
      (let [dir (if (= (get msg "direction") "h") :h :v)
            cmd (or (get msg "cmd") (default-shell))
            args (or (get msg "args") [])
            cwd (get msg "cwd")
            p (split-active-tab! dir cmd args cwd)]
        (compose-and-send-frame! true)
        (send-json-line! fd {:ok (some? p) :pane_id (when p (:id p))})
        :done)

      (= op "send-keys")
      (let [ref (get msg "target")
            text (str (get msg "text" ""))
            enter? (if (nil? (get msg "enter")) true (boolean (get msg "enter")))
            hit (if (or (nil? ref) (= ref ""))
                  (let [t (active-tab-obj st)] (when (and t (not= (:kind t) :work)) {:tab t :pane (active-pane-obj t)}))
                  (find-pane-by-ref st ref))]
        (if (and hit (:pane hit))
          (do
            (thaw-pane-if-frozen! (:pane hit))
            (pty-send! (:pty-id (:pane hit)) (if enter? (str text "\r") text))
            (send-json-line! fd {:ok true :pane_id (:id (:pane hit))}))
          (send-json-line! fd {:ok false :error (str "target not found: " ref)}))
        :done)

      (= op "read-pane")
      (let [ref (get msg "target")
            fmt (str (get msg "format" "plain"))
            unwrap? (boolean (get msg "unwrap"))
            hit (if (or (nil? ref) (= ref ""))
                  (let [t (active-tab-obj st)] (when (and t (not= (:kind t) :work)) {:tab t :pane (active-pane-obj t)}))
                  (find-pane-by-ref st ref))]
        (if (and hit (:pane hit))
          (let [content (ec.vt/format (:vt-id (:pane hit)) fmt unwrap?)]
            (send-json-line! fd {:ok true :pane_id (:id (:pane hit)) :format fmt :content content}))
          (send-json-line! fd {:ok false :error (str "target not found: " ref)}))
        :done)

      (= op "grep-panes")
      (let [pat (str (get msg "pattern" ""))]
        (send-json-line! fd {:ok true :pattern pat :matches (grep-panes pat)})
        :done)

      (= op "project-filter")
      (let [pf (get msg "project")]
        (reset! *state* (assoc @*state* :project-filter (if (and (string? pf) (> (count pf) 0)) pf nil)))
        (compose-and-send-frame! true)
        (send-json-line! fd {:ok true :project_filter (:project-filter @*state*)})
        :done)

      (= op "layout-save")
      (do (send-json-line! fd (save-layout! (get msg "name"))) :done)

      (= op "layout-load")
      (let [res (load-layout! (get msg "name"))]
        (compose-and-send-frame! true)
        (send-json-line! fd res)
        :done)

      (= op "layout-list")
      (do (send-json-line! fd {:ok true :layouts (list-layouts)}) :done)

      (= op "set-theme")
      (let [theme (if (= (get msg "theme") "light") "light" "dark")]
        (reset! *state* (assoc @*state* :theme theme))
        (compose-and-send-frame! true)
        (send-json-line! fd {:ok true :theme theme})
        :done)

      (= op "snapshots")
      (do (send-json-line! fd {:ok true :pane_id (get msg "target") :snapshots (snapshots (get msg "target"))}) :done)

      (= op "mesh-add")
      (do (send-json-line! fd {:ok true :peer (add-mesh-peer! (get msg "name") (get msg "host") (get msg "port")
                                                              (get msg "token") (get msg "scope") (get msg "caps"))}) :done)

      (= op "peer-connect")
      (let [uri (get msg "uri")]
        (if (and (string? uri) (> (count uri) 0))
          (send-json-line! fd (connect-peer-uri! uri))
          (send-json-line! fd {:ok true :peer (add-mesh-peer! (get msg "name") (get msg "host") (get msg "port")
                                                              (get msg "token") (get msg "scope") (get msg "caps"))}))
        :done)

      (= op "peer-remove")
      (do (send-json-line! fd (remove-mesh-peer! (get msg "name"))) :done)

      (= op "grant-list")
      (do (send-json-line! fd {:ok true
                               :user (current-user-name)
                               :grants (grants)
                               :peers (peers)
                               :users (discover-workstation-users)
                               :invites (extract-inbox-invites (get-in st [:work :messages]))}) :done)

      (= op "grant-create")
      (let [r (grant-peer! (get msg "grantee") msg)
            sent (when (and (:ok r) (boolean (get msg "notify")))
                   (share-grant-via-inbox! (get msg "grantee")))]
        (send-json-line! fd (if sent (assoc r :inbox sent) r))
        :done)

      (= op "grant-revoke")
      (do (send-json-line! fd (revoke-peer! (get msg "grantee"))) :done)

      (= op "grant-send-inbox")
      (do (send-json-line! fd (share-grant-via-inbox! (get msg "grantee"))) :done)

      (= op "notifications-list")
      (do (send-json-line! fd {:ok true :notifications (pending-notifications)}) :done)

      (= op "approve-notification")
      (let [r (approve-notification! (get msg "id") msg)]
        (compose-and-send-frame! true)
        (send-json-line! fd r)
        :done)

      (= op "dismiss-notification")
      (let [r (dismiss-notification! (get msg "id"))]
        (compose-and-send-frame! true)
        (send-json-line! fd r)
        :done)

      (= op "ingest-inbox-message")
      (let [m (or (get msg "message") msg)
            cnt (ingest-inbox-actions! [m])]
        (compose-and-send-frame! true)
        (send-json-line! fd {:ok true :count cnt :notifications (pending-notifications)})
        :done)

      (= op "mesh-eval")
      (do (send-json-line! fd (mesh-eval (get msg "peer") (str (get msg "code" "")))) :done)

      (= op "mesh-map")
      (do (send-json-line! fd {:ok true :results (mesh-map (str (get msg "code" "")))}) :done)

      (= op "mesh-read-pane")
      (do (send-json-line! fd (mesh-read-pane (get msg "peer") (get msg "target") (get msg "format") (boolean (get msg "unwrap")))) :done)

      (= op "mesh-send-keys")
      (do (send-json-line! fd (mesh-send-keys (get msg "peer") (get msg "target") (str (get msg "text" ""))
                                              (if (nil? (get msg "enter")) true (boolean (get msg "enter"))))) :done)

      (= op "mesh-status")
      (do (send-json-line! fd {:ok true :local (:session st) :peers (peers) :grants (grants) :state (build-mobile-state-json true)}) :done)

      (= op "mesh-grep")
      (do (send-json-line! fd {:ok true :pattern (get msg "pattern") :matches (mesh-grep-all (str (get msg "pattern" "")))}) :done)

      (= op "tailnet-snapshot")
      (let [since-tx (parse-int-safe (str (or (get msg "since_tx") 0)) 0)
            local? (boolean (get msg "local"))]
        (send-json-line! fd (tailnet-snapshot-response {:since-tx since-tx :local? local?}))
        :done)

      (= op "tailnet-action")
      (do (send-json-line! fd (handle-tailnet-action! msg {:ok true :grant nil})) :done)

      (= op "handoff-send")
      (let [res (perform-handoff-send! (str (get msg "sock" "")))]
        (send-json-line! fd res)
        :done)

      (= op "eval")
      (let [code (str (get msg "code" ""))
            result (try
                     {:ok true :value (str (guarded-eval-string code))}
                     (catch e
                       {:ok false :error (str e)}))]
        (compose-and-send-frame! true)
        (send-json-line! fd result)
        :done)

      (= op "shutdown")
      (do
        (send-json-line! fd {:ok true :shutdown true})
        (detach-client! "shutdown")
        ;; Under a service manager the panes outlive the daemon: their PTYs
        ;; stay in the fd store for the next start. Close a tab to end a pane.
        (when-not (supervised?)
          (doseq [t (:tabs @*state*)]
            (doseq [p (:panes t)]
              (close-pane-resources! p))))
        (reset! *state* (assoc @*state* :running false))
        :done)

      :else
      (do
        (send-json-line! fd {:ok false :error (str "unknown op: " op)})
        :done))))

(defn process-fd-lines! [fd buf is-client?]
  (loop [rem buf client? is-client?]
    (let [nl (index-of rem "\n")]
      (if (or (nil? nl) (< nl 0))
        {:buf rem :client? client? :closed false}
        (let [line (trim (subs rem 0 nl))
              rest-buf (subs rem (+ nl 1) (count rem))]
          (if (= (count line) 0)
            (recur rest-buf client?)
            (let [msg (try (ec.data.codec.json/decode line) (catch _ nil))
                  action (if (map? msg) (handle-rpc-msg! fd msg) :done)]
              (cond
                (= action :attached) (recur rest-buf true)
                (= action :keep)     (recur rest-buf client?)
                (= action :closed)   {:buf "" :client? client? :closed true}
                :else                {:buf "" :client? false :closed true}))))))))


;; ── Wave 4: Mobile & Browser Harness HTTP Server + Zero-Drop Handoff ─────────

(defn load-mobile-html []
  (web-ui/render-page))

(defn url-param [query key]
  (if (or (nil? query) (= (count query) 0))
    nil
    (let [parts (String/split query "&")
          prefix (str key "=")]
      (first (keep #(when (starts-with? % prefix) (subs % (count prefix) (count %))) parts)))))

(defn parse-content-length [headers-str]
  (let [lines (String/split headers-str "\r\n")]
    (or (first
          (keep (fn [l]
                  (let [dl (lower-str l)]
                    (when (starts-with? dl "content-length:")
                      (parse-int-safe (trim (subs l 15 (count l))) 0))))
                lines))
        0)))

(defn http-request-complete? [raw]
  (let [sep (index-of raw "\r\n\r\n")]
    (if (or (nil? sep) (< sep 0))
      false
      (let [hdrs (subs raw 0 sep)
            body (subs raw (+ sep 4) (count raw))
            clen (parse-content-length hdrs)]
        (>= (ec.str/byte-size body) clen)))))

(defn http-respond! [fd status ctype body]
  (let [bstr (str (or body ""))
        blen (ec.str/byte-size bstr)
        resp (str "HTTP/1.1 " status "\r\nContent-Type: " ctype "\r\nContent-Length: " blen
                  "\r\nCache-Control: no-store, no-cache, must-revalidate"
                  "\r\nAccess-Control-Allow-Origin: *\r\nConnection: close\r\n\r\n" bstr)]
    (ec.unix/write fd resp)
    (ec.unix/close fd)))

(defn collapse-substr-runs [s needle repl max-iters]
  (loop [cur s iters 0]
    (if (or (>= iters max-iters) (nil? (index-of cur needle)))
      cur
      (recur (join repl (String/split cur needle)) (+ iters 1)))))

(defn clamp-wide-vt-rules [vt-str max-run]
  (let [lines (String/split (str (or vt-str "")) "\n")
        n (count lines)
        tail (if (> n 140) (subvec (vec lines) (- n 140)) lines)
        joined (join "\n" tail)
        r-half (repeat-str "─" (max 4 (quot max-run 2)))
        r-full (str r-half r-half)
        e-half (repeat-str "═" (max 4 (quot max-run 2)))
        e-full (str e-half e-half)
        m-half (repeat-str "━" (max 4 (quot max-run 2)))
        m-full (str m-half m-half)]
    (-> joined
        (collapse-substr-runs r-full r-half 8)
        (collapse-substr-runs e-full e-half 8)
        (collapse-substr-runs m-full m-half 8)
        (collapse-substr-runs "        " "  " 8))))


;; ── Structured Agent Feed & Approval Parser (/api/pane?format=agent) ─────────

(defn- str-replace-chars [s chars repl]
  (loop [i 0 out ""]
    (if (>= i (count s))
      out
      (let [ch (subs s i (+ i 1))]
        (recur (+ i 1) (str out (if (contains? chars ch) repl ch)))))))

(defn- cmd-stdout [res]
  (cond
    (vector? res) (str (first res))
    (string? res) res
    :else ""))

(defn- spinner-or-chrome-line? [s]
  (let [t (trim (str (or s "")))]
    (or (tui-chrome-line? t)
        (starts-with? t "╭")
        (starts-with? t "╰")
        (starts-with? t "│")
        (starts-with? t "┌")
        (starts-with? t "└")
        (starts-with? t "├")
        (starts-with? t "┤")
        (starts-with? t "┃")
        (starts-with? t "━")
        (starts-with? t "─")
        (contains-ci? t "esc to interrupt")
        (contains-ci? t "ctrl+c to interrupt")
        (contains-ci? t "shift+tab to cycle")
        (contains-ci? t "bypass permissions on")
        (starts-with? t "⠋") (starts-with? t "⠙") (starts-with? t "⠹")
        (starts-with? t "⠸") (starts-with? t "⠼") (starts-with? t "⠴")
        (starts-with? t "⠦") (starts-with? t "⠧") (starts-with? t "⠇")
        (starts-with? t "⠏") (starts-with? t "⣾") (starts-with? t "⣽")
        (starts-with? t "⣻") (starts-with? t "⢿") (starts-with? t "⡿")
        (starts-with? t "⣟") (starts-with? t "⣯") (starts-with? t "⣷"))))

(defn parse-approval-from-tail [plain-text st-str]
  (let [raw-ls (vec (filter #(> (count (trim %)) 0) (String/split (str (or plain-text "")) "\n")))
        n (count raw-ls)
        tail-ls (if (> n 18) (subvec raw-ls (- n 18)) raw-ls)
        tail (join "\n" tail-ls)
        is-blocked? (= (str (or st-str "")) "blocked")
        has-allow-menu? (or (contains-ci? tail "Allow once")
                            (contains-ci? tail "Allow always")
                            (contains-ci? tail "Yes, allow")
                            (contains-ci? tail "Do you want to proceed?")
                            (contains-ci? tail "No, and tell"))
        has-yn? (or (contains-ci? tail "[Y/n]")
                    (contains-ci? tail "[y/N]")
                    (contains-ci? tail "(y/n)")
                    (contains-ci? tail "Approve this"))
        has-enter? (contains-ci? tail "Press Enter to continue")]
    (when (or is-blocked? has-allow-menu? has-yn? has-enter?)
      (let [ctx-ls (vec (filter #(and (not (spinner-or-chrome-line? %))
                                      (not (contains-ci? % "Allow once"))
                                      (not (contains-ci? % "Allow always"))
                                      (not (contains-ci? % "No, and tell"))
                                      (not (contains-ci? % "Esc to cancel")))
                                tail-ls))
            cn (count ctx-ls)
            detail (join "\n" (if (> cn 4) (subvec ctx-ls (- cn 4)) ctx-ls))]
        (cond
          has-allow-menu?
          {:title "Permission required"
           :detail detail
           :options (vec (concat
                           [{:label "Allow once" :keys "1\r" :style "approve"}]
                           (when (or (contains-ci? tail "Allow always")
                                     (contains-ci? tail "Yes, allow all")
                                     (contains-ci? tail "session"))
                             [{:label "Allow always" :keys "2\r" :style "secondary"}])
                           [{:label "Deny" :keys "\u001b" :style "reject"}]))}

          has-yn?
          {:title "Confirmation required"
           :detail detail
           :options [{:label "Approve" :keys "y\r" :style "approve"}
                     {:label "Reject" :keys "n\r" :style "reject"}]}

          has-enter?
          {:title "Waiting to continue"
           :detail detail
           :options [{:label "Continue" :keys "\r" :style "approve"}
                     {:label "Cancel" :keys "\u001b" :style "reject"}]}

          is-blocked?
          {:title "Agent needs input"
           :detail detail
           :options []}

          :else nil)))))

(defn- tool-target-from-input [tname inp]
  (if (not (map? inp))
    ""
    (str (or (get inp "file_path")
             (get inp "path")
             (get inp "command")
             (get inp "pattern")
             (get inp "query")
             (get inp "url")
             (get inp "description")
             ""))))

(defn- truncate-str [s max-len]
  (let [v (str (or s ""))]
    (if (> (count v) max-len)
      (str (subs v 0 max-len) "...")
      v)))

(defn- make-edit-diff-block [id inp]
  (let [fp (str (or (get inp "file_path") (get inp "path") "file"))
        old-s (str (or (get inp "old_string") ""))
        new-s (str (or (get inp "new_string") ""))
        old-ls (if (> (count old-s) 0) (String/split old-s "\n") [])
        new-ls (if (> (count new-s) 0) (String/split new-s "\n") [])
        patch (join "\n" (concat (map #(str "- " %) (take 30 old-ls))
                                 (map #(str "+ " %) (take 30 new-ls))))]
    {:id (str id "-diff")
     :type "diff"
     :file fp
     :added (count new-ls)
     :removed (count old-ls)
     :patch (truncate-str patch 2400)}))

(defn read-claude-transcript-blocks
  "Blocks from the transcript the pane's Claude reported (never a folder guess:
   with two agents in one folder the newest file is often the other one)."
  [jpath]
  (do
    (when (and (string? jpath) (> (count jpath) 0))
      (let [raw (try
                  (let [out (ec.sys/cmd "tail" ["-c" "98304" jpath])]
                    (cmd-stdout out))
                  (catch _ ""))]
        (when (> (count raw) 0)
          (let [lines (String/split raw "\n")
                parsed (reduce
                         (fn [acc ln]
                           (let [t (trim ln)]
                             (if (not (starts-with? t "{"))
                               acc
                               (let [obj (try (ec.data.codec.json/decode t) (catch _ nil))]
                                 (if (not (map? obj))
                                   acc
                                   (let [typ (str (or (get obj "type") ""))
                                         msg (get obj "message")
                                         content (when (map? msg) (get msg "content"))
                                         idx (:idx acc)]
                                     (cond
                                       (and (= typ "user") (string? content) (> (count (trim content)) 0))
                                       (let [ct (trim content)]
                                         (if (or (starts-with? ct "<local-command")
                                                 (starts-with? ct "<command-name"))
                                           acc
                                           {:idx (+ idx 1)
                                            :blocks (conj (:blocks acc)
                                                          {:id (str "u-" idx)
                                                           :type "user"
                                                           :text (truncate-str ct 1800)})
                                            :tool-idx (:tool-idx acc)}))

                                       (and (= typ "user") (sequential? content))
                                       (reduce
                                         (fn [a item]
                                           (if (and (map? item) (= (get item "type") "tool_result"))
                                             (let [tid (str (or (get item "tool_use_id") ""))
                                                   bi (get (:tool-idx a) tid)
                                                   is-err (boolean (get item "is_error"))
                                                   rc (get item "content")
                                                   rtxt (cond
                                                          (string? rc) rc
                                                          (sequential? rc) (join "\n" (keep #(when (map? %) (get % "text")) rc))
                                                          :else "")]
                                               (if (and (some? bi) (< bi (count (:blocks a))))
                                                 (let [old-b (nth (:blocks a) bi)
                                                       upd (assoc old-b
                                                                  :status (if is-err "error" "done")
                                                                  :output (truncate-str (trim rtxt) 1400))]
                                                   (assoc a :blocks (assoc (:blocks a) bi upd)))
                                                 a))
                                             a))
                                         acc
                                         content)

                                       (and (= typ "assistant") (sequential? content))
                                       (reduce
                                         (fn [a item]
                                           (if (not (map? item))
                                             a
                                             (let [it-t (str (or (get item "type") ""))
                                                   ni (:idx a)]
                                               (cond
                                                 (and (= it-t "text") (> (count (trim (str (or (get item "text") "")))) 0))
                                                 {:idx (+ ni 1)
                                                  :blocks (conj (:blocks a)
                                                                {:id (str "a-" ni)
                                                                 :type "assistant"
                                                                 :markdown (truncate-str (trim (str (get item "text"))) 4000)})
                                                  :tool-idx (:tool-idx a)}

                                                 (= it-t "tool_use")
                                                 (let [tid (str (or (get item "id") (str "t-" ni)))
                                                       tname (str (or (get item "name") "Tool"))
                                                       inp (get item "input")
                                                       target (truncate-str (tool-target-from-input tname inp) 120)
                                                       tb {:id tid
                                                           :type "tool"
                                                           :name tname
                                                           :target target
                                                           :status "running"
                                                           :detail (truncate-str (try (ec.data.codec.json/encode inp) (catch _ "")) 1200)}
                                                       blks1 (conj (:blocks a) tb)
                                                       tpos (- (count blks1) 1)
                                                       blks2 (if (and (or (= tname "Edit") (= tname "MultiEdit"))
                                                                      (map? inp)
                                                                      (or (some? (get inp "old_string")) (some? (get inp "new_string"))))
                                                               (conj blks1 (make-edit-diff-block tid inp))
                                                               blks1)]
                                                   {:idx (+ ni 1)
                                                    :blocks blks2
                                                    :tool-idx (assoc (:tool-idx a) tid tpos)})

                                                 :else a))))
                                         acc
                                         content)

                                       :else acc)))))))
                         {:idx 0 :blocks [] :tool-idx {}}
                         lines)
                blks (:blocks parsed)
                n (count blks)]
            (when (> n 0)
              (if (> n 40) (subvec blks (- n 40)) blks))))))))

(defn- agy-chrome-line? [ln]
  (let [t (trim (str (or ln "")))]
    (or (= t ">")
        (= t "❯")
        (= t "? for shortcuts")
        (= t "esc to cancel")
        (starts-with? t "└ Tip: Press ctrl+o")
        (starts-with? t "──────────"))))

(defn parse-vt-agent-blocks [plain-text harness]
  (let [raw-ls (String/split (str (or plain-text "")) "\n")
        clean-ls (vec (filter #(and (not (spinner-or-chrome-line? %))
                                    (not (agy-chrome-line? %)))
                              raw-ls))
        n (count clean-ls)
        tail-ls (if (> n 2000) (subvec clean-ls (- n 2000)) clean-ls)
        flush-cur (fn [blocks kind buf idx]
                    (let [txt (trim (join "\n" buf))]
                      (if (= (count txt) 0)
                        blocks
                        (cond
                          (= kind "diff")
                          (let [added (count (filter #(starts-with? % "+") buf))
                                removed (count (filter #(starts-with? % "-") buf))]
                            (conj blocks {:id (str "vt-" idx) :type "diff" :file "diff" :added added :removed removed :patch (truncate-str txt 2400)}))
                          (= kind "user")
                          (conj blocks {:id (str "vt-" idx) :type "user" :text (truncate-str txt 1200)})
                          (= kind "tool")
                          (let [first-ln (str (or (first buf) "Tool"))
                                rest-txt (trim (join "\n" (rest buf)))]
                            (conj blocks {:id (str "vt-" idx) :type "tool" :name "Tool" :target (truncate-str first-ln 100) :status "done" :output (truncate-str rest-txt 1200)}))
                          :else
                          (conj blocks {:id (str "vt-" idx) :type "assistant" :markdown (truncate-str txt 3200)})))))
        res (reduce
              (fn [acc ln]
                (let [t (trim ln)
                      is-user? (or (and (starts-with? t "❯ ") (> (count (trim (subs t 2))) 0))
                                   (and (starts-with? t "> ") (> (count (trim (subs t 2))) 0))
                                   (and (starts-with? t "You: ") (> (count (trim (subs t 5))) 0)))
                      is-thought? (or (starts-with? t "○ Thought for ")
                                      (starts-with? t "▸ Thought for "))
                      is-agy-tool-line? (or (starts-with? t "● Used ")
                                            (starts-with? t "○ Using ")
                                            (starts-with? t "● Using "))
                      is-tool? (or (starts-with? t "● ") (starts-with? t "⏺ ") (starts-with? t "▪ ")
                                   (starts-with? t "Read(") (starts-with? t "Edit(") (starts-with? t "Bash(")
                                   (starts-with? t "Write(") (starts-with? t "Grep("))
                      is-diff? (or (starts-with? ln "@@ ")
                                   (and (or (starts-with? ln "+") (starts-with? ln "-"))
                                        (not (starts-with? t "---"))
                                        (not (starts-with? t "+++"))
                                        (not (starts-with? t "- "))
                                        (not (starts-with? t "+ "))))]
                  (cond
                    is-user?
                    (let [bs (flush-cur (:blocks acc) (:kind acc) (:buf acc) (:idx acc))
                          stripped (cond
                                     (starts-with? t "❯ ") (subs t 2)
                                     (starts-with? t "> ") (subs t 2)
                                     (starts-with? t "You: ") (subs t 5)
                                     :else t)]
                      {:blocks bs :kind "user" :buf [stripped] :idx (+ (:idx acc) 1)})

                    ;; Agy single-line thought / tool summary: emit immediately and switch back to "assistant"
                    ;; so Agy's actual response lines on the next lines are never swallowed into the tool card.
                    is-thought?
                    (let [bs (flush-cur (:blocks acc) (:kind acc) (:buf acc) (:idx acc))
                          idx1 (+ (:idx acc) 1)
                          stripped (subs t 2)
                          bs2 (conj bs {:id (str "vt-" idx1) :type "tool" :name "Thought"
                                        :target (truncate-str stripped 110) :status "done" :output ""})]
                      {:blocks bs2 :kind "assistant" :buf [] :idx (+ idx1 1)})

                    is-agy-tool-line?
                    (let [bs (flush-cur (:blocks acc) (:kind acc) (:buf acc) (:idx acc))
                          idx1 (+ (:idx acc) 1)
                          running? (or (starts-with? t "○ Using ") (starts-with? t "● Using "))
                          stripped (subs t 2)
                          bs2 (conj bs {:id (str "vt-" idx1) :type "tool" :name "Tools"
                                        :target (truncate-str stripped 110)
                                        :status (if running? "running" "done") :output ""})]
                      {:blocks bs2 :kind "assistant" :buf [] :idx (+ idx1 1)})

                    is-tool?
                    (let [bs (flush-cur (:blocks acc) (:kind acc) (:buf acc) (:idx acc))
                          stripped (if (or (starts-with? t "● ") (starts-with? t "⏺ ") (starts-with? t "▪ "))
                                     (subs t 2)
                                     t)]
                      {:blocks bs :kind "tool" :buf [stripped] :idx (+ (:idx acc) 1)})

                    is-diff?
                    (if (= (:kind acc) "diff")
                      (assoc acc :buf (conj (:buf acc) ln))
                      (let [bs (flush-cur (:blocks acc) (:kind acc) (:buf acc) (:idx acc))]
                        {:blocks bs :kind "diff" :buf [ln] :idx (+ (:idx acc) 1)}))

                    :else
                    (if (and (or (= (:kind acc) "user") (= (:kind acc) "tool")) (= (count t) 0))
                      (let [bs (flush-cur (:blocks acc) (:kind acc) (:buf acc) (:idx acc))]
                        {:blocks bs :kind "assistant" :buf [] :idx (+ (:idx acc) 1)})
                      (if (= (:kind acc) "diff")
                        (let [bs (flush-cur (:blocks acc) (:kind acc) (:buf acc) (:idx acc))]
                          {:blocks bs :kind "assistant" :buf (if (> (count t) 0) [ln] []) :idx (+ (:idx acc) 1)})
                        (assoc acc :buf (conj (:buf acc) ln)))))))
              {:blocks [] :kind "assistant" :buf [] :idx 0}
              tail-ls)
        final-blocks (flush-cur (:blocks res) (:kind res) (:buf res) (:idx res))]
    final-blocks))

(defn- content-fingerprint [s]
  (ec.io.crypto/hex-encode (ec.io.crypto/sha256 (str (or s "")))))

(def *pane-feed-history* (atom {}))
(def *agy-transcript-cache* (atom {}))

(defn- feed-block-key [b]
  (let [tp (str (or (:type b) ""))
        nm (str (or (:name b) ""))
        body (str (or (:text b) (:markdown b) (:target b) (:patch b) ""))
        head (if (> (count body) 48) (subs body 0 48) body)]
    (str tp "|" nm "|" head)))

(defn merge-feed-history! [pane-id fresh-blocks]
  (let [fresh (vec (or fresh-blocks []))]
    (if (or (nil? pane-id) (= (count fresh) 0))
      (vec (or (get @*pane-feed-history* pane-id) fresh))
      (let [prev (vec (or (get @*pane-feed-history* pane-id) []))
            merged
            (if (= (count prev) 0)
              fresh
              (let [f0-key (feed-block-key (first fresh))
                    ;; Find the last occurrence of fresh[0] in prev so scrolled-off
                    ;; history stays intact while the visible viewport updates in place.
                    match-idx (loop [i (- (count prev) 1)]
                                (cond
                                  (< i 0) -1
                                  (= (feed-block-key (nth prev i)) f0-key) i
                                  :else (recur (- i 1))))]
                (if (>= match-idx 0)
                  (vec (concat (subvec prev 0 match-idx) fresh))
                  ;; If fresh[0] is a continuation/growth of prev's last block, replace tail;
                  ;; otherwise append fresh blocks that aren't already in the tail window.
                  (let [tail-keys (set (map feed-block-key (if (> (count prev) 16) (subvec prev (- (count prev) 16)) prev)))
                        novel (vec (filter #(not (contains? tail-keys (feed-block-key %))) fresh))]
                    (vec (concat prev novel))))))
            capped (if (> (count merged) 120) (subvec merged (- (count merged) 120)) merged)]
        (swap! *pane-feed-history* assoc pane-id capped)
        capped))))

(defn read-agy-transcript-blocks [cwd]
  (when (and (string? cwd) (> (count cwd) 0))
    (let [now (now-ms)
          cached (get @*agy-transcript-cache* cwd)]
      (if (and cached (< (- now (:ts cached 0)) 5000))
        (:blocks cached)
        (let [res (try (ec.sys/cmd "agy" ["transcript" cwd]) (catch _ nil))
              out (when (and (map? res) (= (:exit res) 0)) (str (or (:out res) "")))
              lines (if (and (string? out) (> (count out) 0))
                      (vec (filter #(> (count (trim %)) 0) (String/split out "\n")))
                      [])
              blocks (vec
                       (keep-indexed
                         (fn [idx ln]
                           (let [d (try (ec.data.codec.json/decode ln) (catch _ nil))]
                             (when (map? d)
                               (let [role (str (or (get d "role") ""))
                                     txt (trim (str (or (get d "text") "")))
                                     tool (trim (str (or (get d "tool") "")))
                                     summ (trim (str (or (get d "summary") "")))]
                                 (cond
                                   (> (count tool) 0)
                                   {:id (str "agy-" idx) :type "tool" :name "Tools"
                                    :target (truncate-str (if (> (count summ) 0) (str tool " · " summ) tool) 110)
                                    :status "done" :output (truncate-str txt 1200)}
                                   (or (= role "user") (= role "human"))
                                   (when (> (count txt) 0)
                                     {:id (str "agy-" idx) :type "user" :text (truncate-str txt 1200)})
                                   (> (count txt) 0)
                                   {:id (str "agy-" idx) :type "assistant" :markdown (truncate-str txt 3200)}
                                   :else nil)))))
                         lines))]
          (swap! *agy-transcript-cache* assoc cwd {:ts now :blocks blocks})
          (when (> (count blocks) 0) blocks))))))

(defn build-agent-feed [pane tab]
  (let [plain (if (and pane (:vt-id pane)) (ec.vt/format (:vt-id pane) "plain" true) "")
        harness (str (or (:harness pane) "shell"))
        st-str (str (or (:state pane) "idle"))
        cwd (str (or (:cwd pane) ""))
        pid (when pane (:id pane))
        vt-blocks (merge-feed-history! pid (parse-vt-agent-blocks plain harness))
        convo (when pane (:conversation pane))
        t-blocks (cond
                   (= harness "codex") (codex-watch/mobile-blocks (:session convo))
                   (= harness "claude") (read-claude-transcript-blocks (:transcript convo))
                   (= harness "agy")    (read-agy-transcript-blocks cwd)
                   :else nil)
        blocks (if (and (sequential? t-blocks) (> (count t-blocks) 0))
                 t-blocks
                 vt-blocks)
        source (if (and (sequential? t-blocks) (> (count t-blocks) 0)) "transcript" "vt")
        ;; When the agent reports its own state, only a blocked agent has a prompt to answer;
        ;; "Allow once" quoted in its output is not one.
        approval (when (or (nil? (:report convo)) (= st-str "blocked"))
                   (parse-approval-from-tail plain st-str))
        summary (str (or (when tab (:summary tab)) ""))
        chips (or (when tab (:chips tab)) [])
        activity (cond
                   (= st-str "working") {:state "working" :label (if (> (count summary) 0) summary "Working...")}
                   (= st-str "blocked") {:state "blocked" :label (or (:title approval) "Needs input")}
                   (= st-str "stuck")   {:state "stuck" :label (or (when tab (:watchdog-reason tab)) "Stuck")}
                   (= st-str "done")    {:state "done" :label "Ready"}
                   :else                {:state st-str :label "Idle"})
        fp (content-fingerprint (ec.data.codec.json/encode [source blocks summary chips activity approval (:session convo) (:conversation-dup? pane)]))]
    {:ok (some? pane)
     :pane_id (when pane (:id pane))
     :format "agent"
     :source source
     :harness harness
     :state st-str
     :summary summary
     :chips chips
     :activity activity
     :approval approval
     :conversation (when convo {:session (:session convo) :via (:via convo)
                                :duplicate (boolean (:conversation-dup? pane))})
     :blocks blocks
     :hash fp}))

(def *host-health-cache* (atom {:ts 0 :val nil}))
(defn- sample-host-health []
  (let [now (now-ms)
        c @*host-health-cache*]
    (if (and (:val c) (< (- now (:ts c 0)) 3000))
      (:val c)
      (let [mi (or (read-trimmed-file "/proc/meminfo") "")
            find-kb (fn [k]
                      (let [ls (String/split mi "\n")
                            m (first (filter #(starts-with? % k) ls))]
                        (if m
                          (let [parts (vec (filter #(> (count %) 0) (String/split (trim m) " ")))]
                            (parse-int-safe (nth parts 1 "0") 0))
                          0)))
            tot (find-kb "MemTotal:")
            avail (find-kb "MemAvailable:")
            pct (if (> tot 0) (int (/ (* (- tot avail) 100) tot)) 0)
            avail-gb (/ (int (* (/ avail 1048576.0) 10)) 10.0)
            psi-txt (or (read-trimmed-file "/proc/pressure/memory") "")
            psi-idx (index-of psi-txt "avg10=")
            psi-mem (if (and (some? psi-idx) (>= psi-idx 0))
                      (let [sub (subs psi-txt (+ psi-idx 6))
                            sp (index-of sub " ")]
                        (if (and (some? sp) (> sp 0)) (subs sub 0 sp) "0.00"))
                      "0.00")
            v {:mem_pct pct :mem_avail_gb avail-gb :psi_mem psi-mem}]
        (reset! *host-health-cache* {:ts now :val v})
        v))))

(defn build-mobile-state-json [include-peers? & [rail?]]
  (let [st @*state*
        items (triage-items st)
        ;; Only the interactive state endpoint needs rail ordering. Keep
        ;; TUI sort functions on the server and out of the Datom poll loop.
        project-order (when rail?
                        (into {} (map-indexed (fn [i item] [(:pane-id item) i])
                                              (:items (wm/triage-layout items :project @*triage-order*)))))
        local-triage
        (vec (map (fn [it]
                    (let [txt (ec.vt/format (:vt-id it) "plain" true)
                          ls (vec (filter #(> (count (trim %)) 0) (String/split txt "
")))
                          tail (if (> (count ls) 10) (subvec ls (- (count ls) 10)) ls)]
                      {:tab_id (:tab-id it)
                       :project_order (get project-order (:pane-id it))
                       :rail_status (:status (wm/rail-row it))
                       :rail_glyph (:glyph (wm/rail-row it))
                       :tab_name (:tab-name it)
                       :pane_id (:pane-id it)
                       :harness (:harness it)
                       :yolo (boolean (:yolo it))
                       :project (:project it)
                       :state (:state it)
                       :unread (boolean (:unread it))
                       :frozen (boolean (:frozen? it))
                       :last_activity (or (:last-activity it) 0)
                       :fg_proc (or (:fg-proc it) "")
                       :cwd (or (:cwd it) "")
                       :summary (or (:summary it) "")
                       :chips (or (:chips it) [])
                       :watchdog_reason (or (:watchdog-reason it) "")
                       :bucket (or (:bucket it) "active")
                       :park_note (or (:park-note it) "")
                       :approval (when (= (:state it) "blocked") (parse-approval-from-tail txt (:state it)))
                       :host "local"
                       :preview (join "
" tail)}))
                  items))
        remote-triage
        (if include-peers?
          (reduce
            (fn [acc peer]
              (let [r (peer-req peer "GET" "/api/state?local=1" "")
                    ts (when (and (map? r) (not= (get r "ok") false)) (or (get r "triage") []))]
                (into acc (map #(assoc % "host" (:name peer)) ts))))
            []
            @*peers*)
          [])]
    {:ok true
     :user (current-user-name)
     :boot_id @*boot-id*
     :host_health (sample-host-health)
     :session (:session st)
     :theme (:theme st)
     :backend (ec.vt/backend)
     :copilot_yolo (boolean @*copilot-yolo*)
     :init_status @*init-status*
     :focused_cwd (focused-cwd)
     :focused_project (focused-project)
     :tm_links @*tm-links*
     :prompts (vec (sort-by :id (map (fn [[k v]]
                                       {:id (str k)
                                        :title (str (or (:title v) k))
                                        :desc (str (or (:desc v) ""))
                                        :category (name (or (:category v) :prompt))
                                        :quick (boolean (:quick? v))
                                        :template (str (or (:template v) ""))})
                                     @*prompts*)))
     :work_cards (vec (keep (fn [[id spec]]
                              (try
                                {:id (name id)
                                 :title (str (or (:title spec) (name id)))
                                 :body (str (if (:render spec) ((:render spec) st) ""))}
                                (catch _ nil)))
                            @*work-cards*))
     :triage (into local-triage remote-triage)
     :tabs (serialize-tabs st)
     :messages (vec (keep (fn [m]
                           (let [mid (str (or (get m "id") (:id m) ""))]
                             (when (not (contains? @*archived-inbox* mid))
                                    {:id (get m "id")
                                     :thread (get m "thread")
                                     :sender (get m "sender")
                                     :recipients (get m "recipients")
                                     :topic (get m "topic")
                                     :title (get m "title")
                                     :kind (get m "kind")
                                     :created (get m "created")
                                     :body (let [b (str (or (get m "body") ""))]
                                             (if (> (count b) 1800) (str (subs b 0 1800) "…") b))})))
                                  (take 80 (get-in st [:work :messages] []))))
     :projects (get-in st [:work :projects] [])
     :peers (peers)
     :grants (grants)
     :workstation_users (discover-workstation-users)
     :invites (extract-inbox-invites (get-in st [:work :messages] []))
     :notifications (pending-notifications)}))


;; ── Bi-Directional Tailnet Sync (EDN/Datom Snapshot, SSE Stream & Actions) ───

(defn tailnet-request-format [raw-req query]
  (let [qf (lower-str (str (or (url-param query "format") "")))
        accept (lower-str (str (or (http-header raw-req "accept") "")))
        ctype (lower-str (str (or (http-header raw-req "content-type") "")))]
    (cond
      (= qf "json") :json
      (= qf "edn") :edn
      (and (some? (index-of accept "edn")) (>= (index-of accept "edn") 0)) :edn
      (and (some? (index-of accept "application/json")) (>= (index-of accept "application/json") 0)) :json
      (and (some? (index-of ctype "application/json")) (>= (index-of ctype "application/json") 0)) :json
      :else :edn)))

(defn- current-tailnet-input [include-peers?]
  (let [st @*state*
        mob (build-mobile-state-json include-peers?)
        pending-ids (set (keep (fn [n] (let [mid (str (or (:msg_id n) (get n "msg_id") ""))]
                                         (when (> (count mid) 0) mid)))
                               (pending-notifications)))]
    {:ts (now-ms)
     :host (detect-tailnet-ip)
     :user (current-user-name)
     :session (str (or (:session st) "default"))
     :triage (or (:triage mob) [])
     :messages (vec (take 100 (or (get-in st [:work :messages]) [])))
     :inbox-opts {:archived-ids (set (keys @*archived-inbox*))
                  :read-ids (set (keys @*read-threads*))
                  :claimed-ids (set (keys @*claimed-threads*))
                  :pending-notif-msg-ids pending-ids
                  :include-archived? false}}))

(defn- close-tailnet-stream! [fd]
  (try (ec.unix/close fd) (catch _ nil))
  (swap! *tailnet-streams* dissoc fd))

(defn- write-tailnet-stream! [fd text]
  (try
    (ec.unix/write fd text)
    true
    (catch _
      (close-tailnet-stream! fd)
      false)))

(defn- broadcast-tailnet-delta! [prev-snap next-snap tx ts]
  (let [streams @*tailnet-streams*]
    (when (> (count streams) 0)
      (doseq [[fd meta] streams]
        (let [sc (:scope meta)
              fmt (or (:fmt meta) :edn)
              p-sc (if (and (string? sc) (> (count sc) 0))
                     (tailnet-sync/scope-snapshot prev-snap sc)
                     prev-snap)
              n-sc (if (and (string? sc) (> (count sc) 0))
                     (tailnet-sync/scope-snapshot next-snap sc)
                     next-snap)
              delta (tailnet-sync/diff-snapshots p-sc n-sc tx ts)]
          (when (:changed? delta)
            (when (write-tailnet-stream! fd (tailnet-sync/format-sse-event :datoms tx fmt delta))
              (swap! *tailnet-streams* assoc-in [fd :last-tx] tx)
              (swap! *tailnet-streams* assoc-in [fd :last-ping-ms] ts))))))))

(defn refresh-tailnet-snapshot!
  "Recompute canonical Tailnet Sync snapshot, append incremental Datom delta on change,
   and push live SSE updates to all connected subscribers."
  ([] (refresh-tailnet-snapshot! false))
  ([include-peers?]
   (let [ts (now-ms)
         inp (current-tailnet-input include-peers?)
         prev @*tailnet-last-snap*]
     (if (nil? prev)
       (let [tx (swap! *tailnet-tx* + 1)
             snap (tailnet-sync/build-snapshot (assoc inp :tx tx :ts ts))]
         (reset! *tailnet-last-snap* snap)
         (reset! *tailnet-tx-log* [{:tx tx :snap snap :delta nil}])
         snap)
       (let [cand (tailnet-sync/build-snapshot (assoc inp :tx (+ @*tailnet-tx* 1) :ts ts))
             delta (tailnet-sync/diff-snapshots prev cand (+ @*tailnet-tx* 1) ts)]
         (if (:changed? delta)
           (let [tx (swap! *tailnet-tx* + 1)
                 snap (assoc cand :tx tx)
                 d-fixed (assoc delta :tx tx)]
             (reset! *tailnet-last-snap* snap)
             (swap! *tailnet-tx-log*
                    (fn [lg]
                      (let [next-lg (conj (vec lg) {:tx tx :delta d-fixed})]
                        (if (> (count next-lg) 128)
                          (subvec next-lg (- (count next-lg) 128))
                          next-lg))))
             (broadcast-tailnet-delta! prev snap tx ts)
             snap)
           prev))))))

(defn tailnet-snapshot-response
  "Return a full snapshot, incremental delta since :since-tx, or :noop."
  [{:keys [since-tx scope local?]}]
  (let [snap (refresh-tailnet-snapshot! (not local?))
        sc-snap (tailnet-sync/scope-snapshot snap scope)
        cur-tx (:tx sc-snap)
        s-tx (or since-tx 0)]
    (cond
      (or (<= s-tx 0) (> s-tx cur-tx))
      sc-snap

      (= s-tx cur-tx)
      {:ok true
       :schema tailnet-sync/schema-version
       :mode :noop
       :since-tx s-tx
       :tx cur-tx
       :ts (now-ms)
       :counts (:counts sc-snap)
       :datoms []}

      :else
      ;; If unscoped and s-tx is within the ring buffer, merge exact incremental deltas
      (let [lg @*tailnet-tx-log*
            first-logged-tx (or (:tx (first lg)) 0)
            unscoped? (= (count (trim (str (or scope "")))) 0)]
        (if (and unscoped? (>= s-tx first-logged-tx))
          (let [newer (filter #(and (> (:tx %) s-tx) (some? (:delta %))) lg)
                merged-datoms (reduce (fn [acc entry] (into acc (or (get-in entry [:delta :datoms]) []))) [] newer)
                sess-ch (reduce (fn [m entry]
                                  (reduce (fn [mm s] (assoc mm (:entity-id s) s)) m (or (get-in entry [:delta :sessions-changed]) [])))
                                {} newer)
                th-ch (reduce (fn [m entry]
                                (reduce (fn [mm th] (assoc mm (:entity-id th) th)) m (or (get-in entry [:delta :threads-changed]) [])))
                              {} newer)
                rem-ids (vec (distinct (reduce (fn [acc entry] (into acc (or (get-in entry [:delta :removed-ids]) []))) [] newer)))]
            {:ok true
             :schema tailnet-sync/schema-version
             :mode :delta
             :since-tx s-tx
             :tx cur-tx
             :ts (now-ms)
             :changed? (> (count merged-datoms) 0)
             :counts (:counts sc-snap)
             :sessions-changed (vec (vals sess-ch))
             :threads-changed (vec (vals th-ch))
             :removed-ids rem-ids
             :datoms merged-datoms})
          sc-snap)))))

(defn open-tailnet-stream! [fd raw-req query]
  (let [auth (authorize-http-request raw-req "read")
        fmt (tailnet-request-format raw-req query)]
    (if (not (:ok auth))
      (do (http-respond! fd (:status auth) (tailnet-sync/content-type-for fmt)
                         (tailnet-sync/encode-payload fmt {:ok false :error (:error auth)}))
          :closed)
      (let [g (:grant auth)
            scope (when (map? g) (:scope g))
            q-since (parse-int-safe (str (or (url-param query "since_tx")
                                             (http-header raw-req "last-event-id")
                                             "0")) 0)
            local? (= (url-param query "local") "1")
            init-resp (tailnet-snapshot-response {:since-tx q-since :scope scope :local? local?})
            ev-name (if (= (:mode init-resp) :full) :snapshot :datoms)
            hdrs (str "HTTP/1.1 200 OK\r\n"
                      "Content-Type: text/event-stream; charset=utf-8\r\n"
                      "Cache-Control: no-cache, no-store, must-revalidate\r\n"
                      "Connection: keep-alive\r\n"
                      "X-Accel-Buffering: no\r\n"
                      "Access-Control-Allow-Origin: *\r\n\r\n")
            first-frame (tailnet-sync/format-sse-event ev-name (:tx init-resp) fmt init-resp)
            now (now-ms)]
        (if (and (write-tailnet-stream! fd hdrs)
                 (write-tailnet-stream! fd first-frame))
          (do
            (swap! *tailnet-streams* assoc fd {:fmt fmt
                                               :scope scope
                                               :last-tx (:tx init-resp)
                                               :last-ping-ms now})
            :streaming)
          :closed)))))

(defn tick-tailnet-streams! []
  (let [now (now-ms)
        streams @*tailnet-streams*]
    (when (and (> (count streams) 0) (>= (- now @*last-tailnet-sync-ms*) 250))
      (reset! *last-tailnet-sync-ms* now)
      (try (refresh-tailnet-snapshot! false) (catch _ nil))
      ;; Periodic keepalive every 15s for Tailnet / mobile NAT stability
      (let [cur-tx @*tailnet-tx*]
        (doseq [[fd meta] @*tailnet-streams*]
          (when (>= (- now (or (:last-ping-ms meta) 0)) 15000)
            (when (write-tailnet-stream! fd (tailnet-sync/format-sse-keepalive cur-tx))
              (swap! *tailnet-streams* assoc-in [fd :last-ping-ms] now))))))))

(defn send-station-inbox-message!
  "Dispatch through the configured provider or persist a local note."
  [{:keys [reply to topic title text task? thread-id]}]
  (let [body-txt (trim (str (or text "")))]
    (if (= (count body-txt) 0)
      {:ok false :error "empty message text"}
      (let [mock? (= (ec.sys/env "LOOM_MUX_INBOX_MOCK") "1")
            iso-now (try
                      (let [r (ec.sys/cmd "date" ["-u" "+%Y-%m-%dT%H:%M:%SZ"])
                            s (trim (str (if (vector? r) (first r) r)))]
                        (if (> (count s) 10) s (str "9999-" (now-ms))))
                      (catch _ (str "9999-" (now-ms))))
            ;; Optimistic local echo so UI & Tailnet stream reflect the reply immediately
            local-id (str "local-" (now-ms))
            echo-msg {"id" local-id
                      "thread" (or thread-id reply local-id)
                      "sender" (current-user-name)
                      "topic" (or topic "general")
                      "title" (or title "Reply")
                      "kind" (if task? "task" "message")
                      "created" iso-now
                      "body" body-txt}
            res (if mock? {:ok true :mock true}
                    (try (inbox-call :send {:to to :reply reply :message echo-msg})
                         (catch e {:ok false :error (str e)})))]
        (if (:ok res)
          (do (swap! *state* update-in [:work :messages] (fn [ms] (conj (vec (or ms [])) echo-msg)))
              (assoc res :message echo-msg))
          res)))))

(defn- normalize-action-op [op]
  (let [s (str (or op ""))]
    (if (starts-with? s ":") (subs s 1 (count s)) s)))

(defn- action-get [m & ks]
  (loop [rem ks]
    (if (empty? rem)
      nil
      (let [k (first rem)
            v (get m k)]
        (if (some? v) v (recur (rest rem)))))))

(defn handle-tailnet-action!
  "Execute a bi-directional Tailnet quick action on an agent session or Station Inbox thread."
  [msg auth]
  (let [op (normalize-action-op (action-get msg :op "op"))
        host (str (or (action-get msg :host "host") "local"))
        target (str (or (action-get msg :target :id :pane-id :pane_id "target" "id" "pane-id" "pane_id") ""))
        tab-id (str (or (action-get msg :tab-id :tab_id "tab-id" "tab_id") ""))
        thread-id (str (or (action-get msg :thread-id :thread_id :id "thread-id" "thread_id" "id") ""))
        msg-id (str (or (action-get msg :msg-id :msg_id :latest-msg-id :latest_msg_id "msg-id" "msg_id" "latest-msg-id" "latest_msg_id") thread-id))
        g (:grant auth)
        scope (when (map? g) (:scope g))
        res
        (cond
          ;; Route remote peer session actions transparently
          (and (not= host "local") (not= host "")
               (or (= op "session/send-keys") (= op "session/approve") (= op "session/reject") (= op "session/interrupt")))
          (let [peer (find-peer host)]
            (if peer
              (let [r (peer-req peer "POST" "/api/tailnet/action?format=json"
                                (ec.data.codec.json/encode (assoc msg :host "local")))]
                (or r {:ok false :error "peer unreachable"}))
              {:ok false :error (str "unknown peer: " host)}))

          ;; ── Session Quick Actions ──
          (= op "session/focus")
          (let [hit (or (find-pane-by-ref @*state* target)
                        (when (> (count tab-id) 0) (find-pane-by-ref @*state* tab-id)))]
            (if (and hit (:tab hit))
              (do (focus-tab! (:id (:tab hit)))
                  (when (:pane hit) (thaw-pane-if-frozen! (:pane hit)))
                  (try (compose-and-send-frame! true) (catch _ nil))
                  {:ok true :op op :tab-id (:id (:tab hit)) :pane-id (:id (:pane hit))})
              {:ok false :error "session not found"}))

          (or (= op "session/send-keys") (= op "session/approve") (= op "session/reject") (= op "session/interrupt"))
          (let [hit (find-pane-by-ref @*state* target)]
            (if (and hit (:pane hit))
              (if (and (string? scope) (> (count scope) 0) (not (tab-matches-scope? (:tab hit) scope)))
                {:ok false :error "forbidden by grant scope"}
                (let [p (:pane hit)
                      raw-keys (cond
                                 (= op "session/interrupt") "\u0003"
                                 (= op "session/approve") (str (or (action-get msg :keys "keys") "y\r"))
                                 (= op "session/reject") (str (or (action-get msg :keys "keys") "n\r"))
                                 :else (let [txt (str (or (action-get msg :text :keys "text" "keys") ""))
                                             enter? (boolean (action-get msg :enter "enter"))]
                                         (if enter? (str txt "\r") txt)))]
                  (thaw-pane-if-frozen! p)
                  (pty-send! (:pty-id p) raw-keys)
                  (when (or (= op "session/approve") (= op "session/reject"))
                    (swap! *state* update :tabs
                           (fn [ts] (mapv (fn [t]
                                            (if (= (:id t) (:id (:tab hit)))
                                              (assoc t :unread false
                                                     :panes (mapv (fn [pn]
                                                                    (if (= (:id pn) (:id p))
                                                                      (assoc pn :state "working")
                                                                      pn))
                                                                  (:panes t)))
                                              t))
                                          ts))))
                  {:ok true :op op :pane-id (:id p)}))
              {:ok false :error "session not found"}))

          (= op "session/thaw")
          (let [hit (find-pane-by-ref @*state* target)]
            (if (and hit (:pane hit))
              (do (thaw-pane-if-frozen! (:pane hit))
                  (swap! *state* update :tabs
                         (fn [ts] (mapv (fn [t]
                                          (assoc t :panes (mapv (fn [pn]
                                                                  (if (= (:id pn) (:id (:pane hit)))
                                                                    (assoc pn :frozen? false :state "idle")
                                                                    pn))
                                                                (:panes t))))
                                        ts)))
                  {:ok true :op op :pane-id (:id (:pane hit))})
              {:ok false :error "session not found"}))

          (= op "session/mark-read")
          (let [hit (or (find-pane-by-ref @*state* target)
                        (when (> (count tab-id) 0) (find-pane-by-ref @*state* tab-id)))]
            (if (and hit (:tab hit))
              (do (swap! *state* update :tabs
                         (fn [ts] (mapv (fn [t] (if (= (:id t) (:id (:tab hit))) (assoc t :unread false) t)) ts)))
                  {:ok true :op op :tab-id (:id (:tab hit))})
              {:ok false :error "session not found"}))

          (or (= op "session/park") (= op "session/unpark") (= op "session/archive"))
          (let [hit (or (when (> (count tab-id) 0) {:tab {:id tab-id}})
                        (find-pane-by-ref @*state* target))
                tid (or (:id (:tab hit)) tab-id)
                bucket (cond (= op "session/park") "parked"
                             (= op "session/archive") "archived"
                             :else "active")]
            (if (> (count (str (or tid ""))) 0)
              (set-triage-bucket! tid bucket (str (or (action-get msg :note "note") "")))
              {:ok false :error "tab-id required"}))

          ;; ── Station Inbox Thread Quick Actions ──
          (= op "thread/reply")
          (let [txt (str (or (action-get msg :text "text") ""))
                topic (action-get msg :topic "topic")
                title (action-get msg :title "title")
                r (send-station-inbox-message! {:reply msg-id :thread-id thread-id :topic topic :title title :text txt})]
            (when (:ok r)
              (swap! *read-threads* assoc thread-id (now-ms))
              (save-triage-state!))
            r)

          (= op "thread/send")
          (send-station-inbox-message! {:to (action-get msg :to "to")
                                        :topic (action-get msg :topic "topic")
                                        :title (action-get msg :title "title")
                                        :text (action-get msg :text "text")
                                        :task? (boolean (action-get msg :task? :task "task?" "task"))})

          (= op "thread/claim")
          (if (> (count thread-id) 0)
            (do
              (swap! *claimed-threads* assoc thread-id (now-ms))
              (swap! *read-threads* assoc thread-id (now-ms))
              (when (> (count msg-id) 0)
                (swap! *claimed-threads* assoc msg-id (now-ms))
                (when (not= (ec.sys/env "LOOM_MUX_INBOX_MOCK") "1")
                  (try (inbox-call :claim msg-id) (catch _ nil))))
              (save-triage-state!)
              {:ok true :op op :thread-id thread-id :claimed true})
            {:ok false :error "thread-id required"})

          (= op "thread/done")
          (if (> (count thread-id) 0)
            (do
              (swap! *read-threads* assoc thread-id (now-ms))
              (archive-inbox-msg! thread-id false)
              (when (and (> (count msg-id) 0) (not= msg-id thread-id))
                (archive-inbox-msg! msg-id false))
              {:ok true :op op :thread-id thread-id :done true})
            {:ok false :error "thread-id required"})

          (or (= op "thread/mark-read") (= op "thread/mark-unread"))
          (if (> (count thread-id) 0)
            (let [unread? (= op "thread/mark-unread")]
              (if unread?
                (do (swap! *read-threads* dissoc thread-id)
                    (when (> (count msg-id) 0) (swap! *read-threads* dissoc msg-id)))
                (do (swap! *read-threads* assoc thread-id (now-ms))
                    (when (> (count msg-id) 0) (swap! *read-threads* assoc msg-id (now-ms)))))
              (save-triage-state!)
              {:ok true :op op :thread-id thread-id :unread? unread?})
            {:ok false :error "thread-id required"})

          (or (= op "thread/archive") (= op "thread/unarchive"))
          (if (> (count thread-id) 0)
            (let [undo? (= op "thread/unarchive")]
              (archive-inbox-msg! thread-id undo?)
              (when (and (> (count msg-id) 0) (not= msg-id thread-id))
                (archive-inbox-msg! msg-id undo?))
              {:ok true :op op :thread-id thread-id :archived? (not undo?)})
            {:ok false :error "thread-id required"})

          (= op "thread/dispatch")
          (let [msgs (or (get-in @*state* [:work :messages]) [])
                m (first (filter #(or (= (str (get % "id")) msg-id)
                                      (= (str (get % "thread")) thread-id))
                                 msgs))
                payload (merge {"id" msg-id "title" (or (action-get msg :title "title") (get m "title") "Inbox Thread")
                                "topic" (or (action-get msg :topic "topic") (get m "topic") "")
                                "sender" (or (action-get msg :sender "sender") (get m "sender") "")
                                "body" (or (action-get msg :body "body") (get m "body") "")}
                               (when-let [h (action-get msg :harness "harness")] {"harness" h}))]
            (dispatch-message-to-agent! payload)
            (swap! *read-threads* assoc thread-id (now-ms))
            (save-triage-state!)
            {:ok true :op op :thread-id thread-id :dispatched true})

          (= op "inbox/refresh")
          {:ok true :op op :count (refresh-messages!)}

          ;; Direct bi-directional Datom transaction from external Enchant clients
          (= op "datom/transact")
          (let [tx-datoms (or (action-get msg :datoms "datoms") [])
                applied (reduce
                          (fn [cnt d]
                            (let [e (str (or (nth d 0) ""))
                                  a (keyword (nth d 1))
                                  v (nth d 2)]
                              (cond
                                (and (starts-with? e "thread/") (= a :thread/unread?))
                                (let [tid (subs e 7 (count e))]
                                  (if v
                                    (swap! *read-threads* dissoc tid)
                                    (swap! *read-threads* assoc tid (now-ms)))
                                  (+ cnt 1))

                                (and (starts-with? e "thread/") (= a :thread/claimed?))
                                (let [tid (subs e 7 (count e))]
                                  (if v
                                    (swap! *claimed-threads* assoc tid (now-ms))
                                    (swap! *claimed-threads* dissoc tid))
                                  (+ cnt 1))

                                (and (starts-with? e "thread/") (= a :thread/archived?))
                                (let [tid (subs e 7 (count e))]
                                  (archive-inbox-msg! tid (not (boolean v)))
                                  (+ cnt 1))

                                (and (starts-with? e "session/") (= a :session/unread?) (not (boolean v)))
                                (let [pid (subs e 8 (count e))
                                      hit (find-pane-by-ref @*state* pid)]
                                  (when (and hit (:tab hit))
                                    (swap! *state* update :tabs
                                           (fn [ts] (mapv (fn [t] (if (= (:id t) (:id (:tab hit))) (assoc t :unread false) t)) ts))))
                                  (+ cnt 1))

                                :else cnt)))
                          0 tx-datoms)]
            (save-triage-state!)
            {:ok true :op op :applied applied})

          :else
          {:ok false :error (str "unknown tailnet action: " op)})]
    (when (:ok res)
      (try (refresh-tailnet-snapshot! false) (catch _ nil)))
    (assoc res :tx @*tailnet-tx*)))

;; Live REPL helpers for Tailnet Sync inspection & scripting
(defn tailnet-snapshot
  ([] (tailnet-snapshot-response {:since-tx 0 :local? false}))
  ([opts] (tailnet-snapshot-response opts)))

(defn tailnet-action [action-map]
  (handle-tailnet-action! action-map {:ok true :grant nil}))

(defn tailnet-sync-status []
  {:tx @*tailnet-tx*
   :streams (count @*tailnet-streams*)
   :tx-log-size (count @*tailnet-tx-log*)
   :host (detect-tailnet-ip)
   :port @*web-port*})

(def public-paths
  #{"/" "/connect" "/loomux.apk" "/loomux.ipa" "/manifest.json" "/icon.svg" "/sw.js"
    "/enchant-browser.wasm" "/loomux.ecimg" "/favicon.ico" "/api/app-version"})

(declare handle-http-route!)

(defn handle-http-request! [fd raw-req]
  (reset! *http-peer* (get-in @*state* [:http-peers fd]))
  (let [nl (index-of raw-req "\r\n")
        req-line (if (and (some? nl) (>= nl 0)) (subs raw-req 0 nl) raw-req)
        full-path (or (second (String/split req-line " ")) "/")
        q-idx (index-of full-path "?")
        path (if (and (some? q-idx) (>= q-idx 0)) (subs full-path 0 q-idx) full-path)
        auth (when-not (contains? public-paths path) (authorize-http-request raw-req nil))]
    (if (and auth (not (:ok auth)))
      (http-respond! fd (:status auth) "application/json" (ec.data.codec.json/encode {:ok false :error (:error auth)}))
      (handle-http-route! fd raw-req))))

(defn owner-outcomes []
  ;; Only the owner's phone gets explicitly enabled, redacted summaries.
  (try
    (let [root (env-or "XDG_STATE_HOME" (str (env-or "HOME" "") "/.local/state"))
          path (str root "/stellar/outcomes/mobile.json")]
      (if (and (seq @prism/projects) (ec.io.fs/file? path))
        (vec (keep (fn [row]
                     (let [project (get @prism/projects (keyword (get row "project")))]
                       (when (and (true? (:mobile project)) (= (:root project) (get row "root")))
                         (if (true? (:mobile-decisions project))
                           (dissoc row "root")
                           (dissoc row "root" "choices")))))
                   (ec.data.codec.json/decode (ec.io.fs/read path))))
        []))
    (catch _ [])))

(defn queue-phone-answer [auth raw msg]
  (let [id (get msg "id")
        version (get msg "version")
        choice (get msg "choice")
        row (first (filter #(= id (get % "id")) (owner-outcomes)))]
    (if (and (nil? (:grant auth)) (= "owner" (:caller auth)) (= "1" (http-header raw "x-stellar-decision"))
             (= "decision" (get row "state")) (= version (get row "version"))
             (some #(= choice %) (get row "choices"))
             (re-matches #"[a-f0-9]{16}" id) (int? version))
      ;; Do not wait on the foreground daemon for an RPC back into this loop.
      (let [[_ rc] (ec.sys/cmd "/bin/sh"
                     ["-c" "nohup \"$1\" outcome answer \"$2\" \"$3\" \"$4\" </dev/null >/dev/null 2>&1 &"
                      "stellar" (ec.sys/env "LOOM_MUX_BIN") id (str version) choice])]
        {:ok (= rc 0) :queued (= rc 0)})
      {:ok false :error "Decision unavailable. Refresh the project."})))

(defn handle-http-route! [fd raw-req]
  (let [nl (index-of raw-req "\r\n")
        req-line (if (and (some? nl) (>= nl 0)) (subs raw-req 0 nl) raw-req)
        parts (String/split req-line " ")
        method (or (first parts) "GET")
        full-path (or (second parts) "/")
        q-idx (index-of full-path "?")
        path (if (and (some? q-idx) (>= q-idx 0)) (subs full-path 0 q-idx) full-path)
        query (if (and (some? q-idx) (>= q-idx 0)) (subs full-path (+ q-idx 1) (count full-path)) "")
        b-idx (index-of raw-req "\r\n\r\n")
        body (if (and (some? b-idx) (>= b-idx 0)) (subs raw-req (+ b-idx 4) (count raw-req)) "")]
    (cond
      (= path "/")
      (http-respond! fd "200 OK" "text/html; charset=utf-8" (load-mobile-html))

      (= path "/connect")
      (http-respond! fd "200 OK" "text/html; charset=utf-8" (web-ui/render-connect-page (mobile-origin)))

      (= path "/loomux.apk")
      (let [apk-p (find-apk-path)]
        (if (some? apk-p)
          (let [apk-bytes (ec.io.fs/read apk-p)
                blen (ec.str/byte-size apk-bytes)
                hdr (str "HTTP/1.1 200 OK\r\n"
                         "Content-Type: application/vnd.android.package-archive\r\n"
                         "Content-Disposition: attachment; filename=\"Loomux.apk\"\r\n"
                         "Cache-Control: no-store\r\n"
                         "Content-Length: " blen "\r\n"
                         "Connection: close\r\n\r\n")]
            (ec.unix/write fd hdr)
            (ec.unix/write fd apk-bytes)
            (ec.unix/close fd))
          (http-respond! fd "404 Not Found" "text/plain" "Loomux.apk not found")))

      (= path "/loomux.ipa")
      (let [ipa-p (find-ipa-path)]
        (if (some? ipa-p)
          (let [ipa-bytes (ec.io.fs/read ipa-p)
                blen (ec.str/byte-size ipa-bytes)
                hdr (str "HTTP/1.1 200 OK\r\n"
                         "Content-Type: application/octet-stream\r\n"
                         "Content-Disposition: attachment; filename=\"Loomux.ipa\"\r\n"
                         "Cache-Control: no-store\r\n"
                         "Content-Length: " blen "\r\n"
                         "Connection: close\r\n\r\n")]
            (ec.unix/write fd hdr)
            (ec.unix/write fd ipa-bytes)
            (ec.unix/close fd))
          (http-respond! fd "404 Not Found" "text/plain" "Loomux.ipa not found")))

      (= path "/manifest.json")
      (http-respond! fd "200 OK" "application/manifest+json; charset=utf-8" (pwa-manifest-json))

      (= path "/icon.svg")
      (http-respond! fd "200 OK" "image/svg+xml; charset=utf-8" (pwa-icon-svg))

      (= path "/sw.js")
      (http-respond! fd "200 OK" "application/javascript; charset=utf-8" (pwa-sw-js))

      (= path "/enchant-browser.wasm")
      (let [wp (find-wasm-path)]
        (if (some? wp)
          (let [wbytes (ec.io.fs/read wp)
                blen (ec.str/byte-size wbytes)
                hdr (str "HTTP/1.1 200 OK\r\nContent-Type: application/wasm\r\nCache-Control: public, max-age=300\r\nContent-Length: " blen "\r\nConnection: close\r\n\r\n")]
            (ec.unix/write fd hdr)
            (ec.unix/write fd wbytes)
            (ec.unix/close fd))
          (http-respond! fd "404 Not Found" "text/plain" "enchant_browser.wasm not found")))

      (= path "/loomux.ecimg")
      (let [ep (find-ecimg-path)]
        (if (some? ep)
          (let [ebytes (ec.io.fs/read ep)
                blen (ec.str/byte-size ebytes)
                hdr (str "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nCache-Control: public, max-age=300\r\nContent-Length: " blen "\r\nConnection: close\r\n\r\n")]
            (ec.unix/write fd hdr)
            (ec.unix/write fd ebytes)
            (ec.unix/close fd))
          (http-respond! fd "404 Not Found" "text/plain" "loomux.ecimg not found")))

      (= path "/api/app-version")
      (http-respond! fd "200 OK" "application/json" (ec.data.codec.json/encode (read-app-version-json)))

      (= path "/api/peek")
      (http-respond! fd "200 OK" "application/json" (ec.data.codec.json/encode (peek-file (url-param query "path"))))

      (= path "/api/tm/health")
      (http-respond! fd "200 OK" "application/json" (ec.data.codec.json/encode (tm-health)))

      (= path "/api/init-ec")
      (http-respond! fd "200 OK" "text/plain; charset=utf-8" (portable-init-ec-source))

      (= path "/api/tailnet/snapshot")
      (let [fmt (tailnet-request-format raw-req query)
            auth (authorize-http-request raw-req "read")]
        (if (not (:ok auth))
          (http-respond! fd (:status auth) (tailnet-sync/content-type-for fmt)
                         (tailnet-sync/encode-payload fmt {:ok false :error (:error auth)}))
          (let [g (:grant auth)
                scope (or (when (map? g) (:scope g)) (url-param query "scope"))
                since-tx (parse-int-safe (str (or (url-param query "since_tx") "0")) 0)
                local? (= (url-param query "local") "1")
                snap (tailnet-snapshot-response {:since-tx since-tx :scope scope :local? local?})]
            (http-respond! fd "200 OK" (tailnet-sync/content-type-for fmt)
                           (tailnet-sync/encode-payload fmt snap)))))

      (= path "/api/tailnet/stream")
      (open-tailnet-stream! fd raw-req query)

      (and (= method "POST") (= path "/api/tailnet/action"))
      (let [fmt (tailnet-request-format raw-req query)
            ctype (or (http-header raw-req "content-type") (tailnet-sync/content-type-for fmt))
            msg (tailnet-sync/decode-payload body ctype)
            op (normalize-action-op (action-get msg :op "op"))
            req-cap (if (= op "inbox/refresh") "read" "write")
            auth (authorize-http-request raw-req req-cap)]
        (if (not (:ok auth))
          (http-respond! fd (:status auth) (tailnet-sync/content-type-for fmt)
                         (tailnet-sync/encode-payload fmt {:ok false :error (:error auth)}))
          (let [res (handle-tailnet-action! msg auth)]
            (http-respond! fd "200 OK" (tailnet-sync/content-type-for fmt)
                           (tailnet-sync/encode-payload fmt res)))))

      (= path "/api/datom/pull")
      (http-respond! fd "200 OK" "application/json" (ec.data.codec.json/encode (handle-datom-pull)))

      (and (= method "POST") (= path "/api/datom/push"))
      (let [msg (try (ec.data.codec.json/decode body) (catch _ {}))]
        (http-respond! fd "200 OK" "application/json" (ec.data.codec.json/encode (handle-datom-push msg))))

      (= path "/api/phone/status")
      (http-respond! fd "200 OK" "application/json" (ec.data.codec.json/encode {:ok true :phone (phone-status)}))

      (and (= method "POST") (= path "/api/phone/poll"))
      (let [msg (try (ec.data.codec.json/decode body) (catch _ {}))]
        (http-respond! fd "200 OK" "application/json" (ec.data.codec.json/encode (phone-handle-poll msg))))

      (and (= method "POST") (= path "/api/phone/result"))
      (let [msg (try (ec.data.codec.json/decode body) (catch _ {}))]
        (http-respond! fd "200 OK" "application/json" (ec.data.codec.json/encode (phone-handle-result msg))))

      (and (= method "POST") (= path "/api/share"))
      (let [msg (try (ec.data.codec.json/decode body) (catch _ {}))]
        (http-respond! fd "200 OK" "application/json" (ec.data.codec.json/encode (handle-android-share msg))))

      (= path "/api/status")
      (let [st-json (build-mobile-state-json false)
            triage (or (:triage st-json) [])
            sessions (mapv (fn [pn]
                             (let [st-s (str (or (:state pn) ""))]
                               (let [wd (str (or (:watchdog_reason pn) (:watchdog-reason pn) ""))]
                                 {:id (str (or (:pane_id pn) (:tab_id pn) ""))
                                  :title (str (or (:tab_name pn) "Session"))
                                  :project (str (or (:project pn) ""))
                                  :harness (str (or (:harness pn) ""))
                                  :fg_proc (str (or (:fg_proc pn) ""))
                                  :state st-s
                                  :watchdog_reason wd
                                  :summary (str (or (:summary pn) ""))
                                  :chips (or (:chips pn) [])
                                  :needs_input (or (= st-s "blocked") (= st-s "stuck") (= st-s "error")
                                                   (= st-s "needs-input") (= st-s ":needs-input") (= st-s "needs_input")
                                                   (> (count wd) 0))
                                  :preview (str (or (:preview pn) ""))})))
                           triage)
            inbox (mapv (fn [m]
                          {:id (str (or (get m "id") (:id m) ""))
                           :from (str (or (get m "sender") (:sender m) "Station"))
                           :title (str (or (get m "title") (:title m) "Message"))
                           :unread true})
                        (or (:messages st-json) []))]
        (http-respond! fd "200 OK" "application/json"
                       (ec.data.codec.json/encode {:ok true :host (detect-tailnet-ip) :sessions sessions :inbox inbox :notifications (pending-notifications)})))

      (= path "/api/state")
      (let [auth (authorize-http-request raw-req "read")]
        (if (not (:ok auth))
          (http-respond! fd (:status auth) "application/json" (ec.data.codec.json/encode {:ok false :error (:error auth)}))
          (let [local-only? (= (url-param query "local") "1")
                base (cond-> (build-mobile-state-json (not local-only?) true)
                       (and (nil? (:grant auth)) (= "owner" (:caller auth))) (assoc :outcomes (owner-outcomes)))
                g (:grant auth)
                scoped (if (and (map? g) (> (count (str (or (:scope g) ""))) 0))
                         (let [sc (:scope g)]
                           (-> base
                               (assoc :triage (vec (filter #(tab-matches-scope? % sc) (:triage base))))
                               (assoc :messages [])
                               (assoc :grants [])
                               (assoc :invites [])))
                         base)]
            (http-respond! fd "200 OK" "application/json" (ec.data.codec.json/encode scoped)))))

      (= path "/api/pane")
      (let [auth (authorize-http-request raw-req "read")
            pid (url-param query "id")
            host (or (url-param query "host") "local")
            fmt (or (url-param query "format") "html")
            req-cols (parse-int-safe (url-param query "cols") 0)
            req-rows (parse-int-safe (url-param query "rows") 0)
            req-mode (or (url-param query "mode") "fit")]
        (cond
          (not (:ok auth))
          (http-respond! fd (:status auth) "application/json" (ec.data.codec.json/encode {:ok false :error (:error auth)}))

          (and (not= host "local") (not= host ""))
          (let [peer (find-peer host)
                qs (str "/api/pane?id=" pid "&host=local&format=" fmt
                        (when (> req-cols 0) (str "&cols=" req-cols))
                        (when (> req-rows 0) (str "&rows=" req-rows))
                        "&mode=" req-mode)
                r (when peer (peer-req peer "GET" qs ""))]
            (http-respond! fd "200 OK" "application/json" (ec.data.codec.json/encode (or r {:ok false :error "peer unreachable"}))))

          :else
          (let [hit (find-pane-by-ref @*state* pid)
                g (:grant auth)
                scope-ok? (or (nil? g) (= (count (str (or (:scope g) ""))) 0)
                              (and hit (tab-matches-scope? (:tab hit) (:scope g))))
                pane (when (and hit scope-ok?) (:pane hit))
                tab (when (and hit scope-ok?) (:tab hit))]
            (if (= fmt "agent")
              (http-respond! fd "200 OK" "application/json"
                             (ec.data.codec.json/encode (build-agent-feed pane tab)))
              (let [d-cols (if pane (or (:cols (:rect pane)) 120) 120)
                    d-rows (if pane (or (:rows (:rect pane)) 40) 40)
                    reflow? (and (some? pane) (not= req-mode "full") (> req-cols 0) (< req-cols d-cols))
                    m-cols (if reflow? (max 24 req-cols) d-cols)
                    m-rows (if reflow? (max 16 (if (> req-rows 0) req-rows d-rows)) d-rows)
                    content
                    (if (nil? pane)
                      ""
                      (if reflow?
                        (let [raw-vt (ec.vt/format (:vt-id pane) "vt" true)
                              rule-cap (max 16 (- m-cols 2))
                              clamped (clamp-wide-vt-rules raw-vt rule-cap)
                              mv (ec.vt/new m-rows m-cols)]
                          (try
                            (ec.vt/feed mv clamped)
                            (ec.vt/format mv fmt false)
                            (finally
                              (try (ec.vt/free mv) (catch _ nil)))))
                        (ec.vt/format (:vt-id pane) fmt (= fmt "plain"))))]
                (http-respond! fd "200 OK" "application/json"
                               (ec.data.codec.json/encode {:ok (some? pane)
                                                :pane_id pid
                                                :format fmt
                                                :mode (if reflow? "fit" "full")
                                                :cols m-cols
                                                :rows m-rows
                                                :desktop_cols d-cols
                                                :desktop_rows d-rows
                                                :alt_screen (boolean (and pane (:alt-screen pane)))
                                                :hash (content-fingerprint content)
                                                :content content})))))))

      (= path "/api/snapshots")
      (let [auth (authorize-http-request raw-req "read")
            pid (url-param query "id")
            host (or (url-param query "host") "local")]
        (cond
          (not (:ok auth))
          (http-respond! fd (:status auth) "application/json" (ec.data.codec.json/encode {:ok false :error (:error auth)}))
          (and (not= host "local") (not= host ""))
          (let [peer (find-peer host)
                r (when peer (peer-req peer "GET" (str "/api/snapshots?id=" pid "&host=local") ""))]
            (http-respond! fd "200 OK" "application/json" (ec.data.codec.json/encode (or r {:ok true :snapshots []}))))
          :else
          (http-respond! fd "200 OK" "application/json" (ec.data.codec.json/encode {:ok true :pane_id pid :snapshots (snapshots pid)}))))

      (and (= method "POST") (= path "/api/upload"))
      (let [auth (authorize-http-request raw-req "write")]
        (if (not (:ok auth))
          (http-respond! fd (:status auth) "application/json" (ec.data.codec.json/encode {:ok false :error (:error auth)}))
          (let [msg (try (ec.data.codec.json/decode body) (catch _ {}))
                raw-name (str (or (get msg "name") "image.png"))
                safe-name (join "" (filter #(let [c (str %)]
                                              (or (and (>= (compare c "a") 0) (<= (compare c "z") 0))
                                                  (and (>= (compare c "A") 0) (<= (compare c "Z") 0))
                                                  (and (>= (compare c "0") 0) (<= (compare c "9") 0))
                                                  (= c ".") (= c "-") (= c "_")))
                                           raw-name))
                fname (str (now-ms) "-" (if (> (count safe-name) 0) safe-name "upload.png"))
                b64 (str (or (get msg "data") ""))
                dir "/tmp/loom-mux-uploads"
                dst (str dir "/" fname)]
            (if (= (count b64) 0)
              (http-respond! fd "400 Bad Request" "application/json" (ec.data.codec.json/encode {:ok false :error "empty upload"}))
              (do
                (ec.io.fs/mkdir-p dir)
                (let [b64-tmp (str dst ".b64")]
                  (ec.io.fs/write b64-tmp b64)
                  (ec.sys/cmd "sh" ["-c" (str "base64 -d '" b64-tmp "' > '" dst "' && rm -f '" b64-tmp "'")])
                  (http-respond! fd "200 OK" "application/json" (ec.data.codec.json/encode {:ok true :path dst}))))))))

      (and (= method "POST") (= path "/api/action"))
      (let [msg (try (ec.data.codec.json/decode body) (catch _ {}))
            op (str (get msg "op" ""))
            host (or (get msg "host") "local")
            req-cap (cond
                      (= op "eval") "eval"
                      (or (= op "local-grep") (= op "mesh-grep") (= op "tm-health")) "read"
                      (or (= op "grant-create") (= op "grant-revoke") (= op "grant-send-inbox")
                          (= op "approve-notification") (= op "dismiss-notification") (= op "ingest-inbox-message")
                          (= op "peer-connect") (= op "peer-remove") (= op "mesh-add")
                          (= op "reload-init") (= op "copilot-toggle-yolo")) "admin"
                      :else "write")
            auth (authorize-http-request raw-req req-cap)]
        (cond
          (not (:ok auth))
          (http-respond! fd (:status auth) "application/json" (ec.data.codec.json/encode {:ok false :error (:error auth)}))

          (and (not= host "local") (not= host "") (or (= op "send-keys") (= op "eval")))
          (let [peer (find-peer host)
                r (when peer (peer-req peer "POST" "/api/action"
                                       (ec.data.codec.json/encode (assoc msg "host" "local"))))]
            (http-respond! fd "200 OK" "application/json" (ec.data.codec.json/encode (or r {:ok false :error "peer unreachable"}))))

          :else
          (let [g (:grant auth)
                res
                (cond
                  (= op "outcome-answer") (queue-phone-answer auth raw-req msg)
                  (or (= op "freeze-pane") (= op "thaw-pane"))
                  (let [hit (find-pane-by-ref @*state* (get msg "target"))
                        pane (when hit (:pane hit))
                        tgt (when pane (or (:freeze-target pane) (pane-freeze-target pane)))
                        act (if (= op "freeze-pane") "freeze" "thaw")]
                    (if (nil? tgt)
                      {:ok false :error "pane has no freezeable cgroup/agy session"}
                      (do
                        (try
                          (cond
                            (= (:kind tgt) :agy) (ec.sys/cmd "agy" [act (:sid tgt)])
                            (= (:kind tgt) :ecinit) (ec.sys/cmd "ecctl" [act (:unit tgt)]))
                          (catch _ nil))
                        {:ok true :action act :kind (name (:kind tgt))})))

                  (= op "send-keys")
                  (let [hit (find-pane-by-ref @*state* (get msg "target"))
                        txt (str (get msg "text" ""))
                        enter? (if (nil? (get msg "enter")) false (boolean (get msg "enter")))]
                    (if (and hit (:pane hit))
                      (do (thaw-pane-if-frozen! (:pane hit))
                          (pty-send! (:pty-id (:pane hit)) (if enter? (str txt "\r") txt))
                          {:ok true})
                      {:ok false :error "pane not found"}))

                  (= op "dispatch-msg")
                  (do (dispatch-message-to-agent! msg) {:ok true})

                  (= op "spawn-project")
                  (do (spawn-harness-for-project! {:name (get msg "name") :path (get msg "path") :yolo (get msg "yolo")} (or (get msg "harness") "shell"))
                      {:ok true})

                  (= op "refresh-inbox")
                  {:ok true :count (refresh-messages!)}

                  (= op "mesh-add")
                  {:ok true :peer (add-mesh-peer! (get msg "name") (get msg "host") (get msg "port")
                                                  (get msg "token") (get msg "scope") (get msg "caps"))}

                  (= op "peer-connect")
                  (let [uri (get msg "uri")]
                    (if (and (string? uri) (> (count uri) 0))
                      (connect-peer-uri! uri)
                      {:ok true :peer (add-mesh-peer! (get msg "name") (get msg "host") (get msg "port")
                                                      (get msg "token") (get msg "scope") (get msg "caps"))}))

                  (= op "peer-remove")
                  (remove-mesh-peer! (get msg "name"))

                  (= op "grant-create")
                  (let [r (grant-peer! (get msg "grantee") msg)
                        sent (when (and (:ok r) (boolean (get msg "notify")))
                               (share-grant-via-inbox! (get msg "grantee")))]
                    (if sent (assoc r :inbox sent) r))

                  (= op "grant-revoke")
                  (revoke-peer! (get msg "grantee"))

                  (= op "grant-send-inbox")
                  (share-grant-via-inbox! (get msg "grantee"))

                  (= op "approve-notification")
                  (let [r (approve-notification! (get msg "id") msg)]
                    (try (compose-and-send-frame! true) (catch _ nil))
                    r)

                  (= op "dismiss-notification")
                  (let [r (dismiss-notification! (get msg "id"))]
                    (try (compose-and-send-frame! true) (catch _ nil))
                    r)

                  (= op "ingest-inbox-message")
                  (let [m (or (get msg "message") msg)
                        cnt (ingest-inbox-actions! [m])]
                    (try (compose-and-send-frame! true) (catch _ nil))
                    {:ok true :count cnt :notifications (pending-notifications)})

                  (= op "mesh-eval")
                  (mesh-eval (get msg "peer") (str (get msg "code" "")))

                  (= op "mesh-map")
                  {:ok true :results (mesh-map (str (get msg "code" "")))}

                  (= op "local-grep")
                  (let [hits (grep-panes (str (get msg "pattern" "")))
                        filtered (if (and (map? g) (> (count (str (or (:scope g) ""))) 0))
                                   (vec (filter #(tab-matches-scope? % (:scope g)) hits))
                                   hits)]
                    {:ok true :matches filtered})

                  (= op "mesh-grep")
                  {:ok true :matches (mesh-grep-all (str (get msg "pattern" "")))}

                  (= op "copilot")
                  (run-mux-copilot-sync! (str (get msg "prompt" "")))

                  (= op "copilot-run")
                  (run-last-copilot-cells!)

                  (= op "copilot-toggle-yolo")
                  (toggle-copilot-yolo!)

                  (= op "reload-init")
                  (reload-init!)

                  (= op "run-prompt")
                  (run-prompt! (get msg "id") (get msg "target") (get msg "args"))

                  (= op "set-triage-bucket")
                  (set-triage-bucket! (get msg "tab_id") (get msg "bucket") (get msg "note"))

                  (= op "archive-inbox")
                  (archive-inbox-msg! (get msg "id") (boolean (get msg "undo")))

                  (= op "tm-link")
                  (tm-link-tab! (get msg "tab_id") (get msg "place") (get msg "task") (get msg "dossier"))

                  (= op "tm-sync")
                  (tm-sync-tab! (get msg "tab_id"))

                  (= op "tm-health")
                  (tm-health)

                  (= op "summarize-thread")
                  (let [projs (join ", " (map :name (take 25 (:projects @*state*))))
                        r (harness/summarize-thread! (get msg "title") (get msg "topic") (get msg "body") projs)]
                    (if (:ok r)
                      (merge {:ok true} (:ok r))
                      {:ok false :error (str (:error r))}))

                  (= op "eval")
                  (do
                    (reset! *grant-scope* (when (map? g) (:scope g)))
                    (try {:ok true :value (str (guarded-eval-string (str (get msg "code" ""))))}
                         (catch e {:ok false :error (str e)})
                         (finally (reset! *grant-scope* nil))))

                  :else {:ok false :error (str "unknown action: " op)})]
            (http-respond! fd "200 OK" "application/json" (ec.data.codec.json/encode res)))))

      (= path "/favicon.ico")
      (http-respond! fd "204 No Content" "image/x-icon" "")

      :else
      (http-respond! fd "404 Not Found" "application/json" (ec.data.codec.json/encode {:ok false :error "not found"})))))

(defn session-meta
  "Panes and tabs a successor daemon needs to re-adopt this session's PTYs,
   in pane order. `screens?` adds each pane's rendered screen."
  [screens?]
  (let [st @*state*
        pty-tabs (vec (filter #(not= (:kind %) :work) (:tabs st)))
        all-panes (vec (mapcat :panes pty-tabs))]
    {:panes all-panes
     :meta {:session (:session st)
              :theme (:theme st)
              :rows (:rows st)
              :cols (:cols st)
              :next_tab_id (:next-tab-id st)
              :next_pane_id (:next-pane-id st)
              :active_tab (:active-tab st)
              :tabs (vec (map (fn [t]
                                {:id (:id t) :name (:name t) :job_id (:job-id t) :project (:project t) :harness (:harness t)
                                 :layout (name (or (:layout t) :single)) :active_pane (:active-pane t)
                                 :herdr_pane (:herdr-pane t)
                                 :panes (vec (map (fn [p]
                                                    (let [vp (when screens? (try (ec.vt/render-viewport (:vt-id p) 1 1 true) (catch _ nil)))]
                                                      {:id (:id p) :pid (:pid p) :task_id (:task-id p) :cmd (:cmd p) :args (:args p)
                                                       :cwd (:cwd p) :harness (:harness p) :project (:project p)
                                                       :title (:title p) :state (:state p) :exit (:exit p)
                                                       :alt_screen (boolean (:alt-screen p))
                                                       :mouse_tracking (boolean (:mouse-tracking p))
                                                       :rows (:rows (:rect p)) :cols (:cols (:rect p))
                                                       :cursor_row (or (:cursor-row vp) 0)
                                                       :cursor_col (or (:cursor-col vp) 0)
                                                       :cursor_visible (if (nil? vp) true (boolean (:cursor-visible vp)))
                                                       :vp_ansi (or (:ansi vp) "")
                                                       :vt_snap (if (or (not screens?) (and vp (> (count (or (:ansi vp) "")) 0)))
                                                                  ""
                                                                  (ec.vt/format (:vt-id p) "vt" false))}))
                                                  (:panes t)))})
                              pty-tabs))
              :snapshots (when screens? @*snapshots*)
              :feed_history (when screens? @*pane-feed-history*)}}))

(defn perform-handoff-send! [target-sock]
  (let [st @*state*
        sock-path (socket-path-for (:session st))
        {:keys [panes meta]} (session-meta true)
        pty-ids (vec (map :pty-id panes))]
    ;; Release listening sockets BEFORE sending handoff so Gen-2 can bind the
    ;; exact same Unix socket and TCP mobile port immediately with zero EADDRINUSE.
    (when-let [hfd (:http-listen-fd st)]
      (try (ec.unix/close hfd) (catch _ nil)))
    (when-let [lfd (:listen-fd st)]
      (try (ec.unix/close lfd) (catch _ nil)))
    (try (ec.io.fs/rm sock-path) (catch _ nil))
    (detach-client! "handoff")
    (let [sent (ec.pty/handoff-send target-sock pty-ids (ec.data.codec.json/encode meta))]
      (reset! *state* (assoc @*state* :running false :handed-off true :listen-fd nil :http-listen-fd nil))
      {:ok true :handed_off sent})))

(declare restore-from-rec!)

(defn restore-from-handoff! [handoff-sock]
  (ec.io.fs/mkdir-p (parent-dir handoff-sock))
  (let [hfd (ec.unix/listen handoff-sock)
        rec (ec.pty/handoff-recv hfd [])]
    (ec.unix/close hfd)
    (try (ec.io.fs/rm handoff-sock) (catch _ nil))
    (restore-from-rec! {:meta (ec.data.codec.json/decode (:meta rec)) :ptys (:ptys rec)})))

(defn fdstore-meta-path [session]
  (str (parent-dir (socket-path-for session)) "/" session ".fdstore.json"))

(defn restore-from-fdstore!
  "Re-adopt the PTYs the service manager kept for this unit. Panes whose fd
   did not survive are left out; a stored fd with no recorded pane becomes
   a plain shell tab, so nothing alive is ever dropped."
  [session got]
  (let [by-name (into {} (map (fn [g] [(:name g) (:fd g)]) got))
        meta (or (try (ec.data.codec.json/decode (ec.io.fs/read (fdstore-meta-path session))) (catch _ nil)) {})
        known (atom #{})
        tabs (vec (keep (fn [t]
                          (let [panes (vec (filter (fn [p] (contains? by-name (fdstore-name (get p "id"))))
                                                   (or (get t "panes") [])))]
                            (swap! known into (map #(fdstore-name (get % "id")) panes))
                            (when (seq panes) (assoc t "panes" panes))))
                        (or (get meta "tabs") [])))
        next-pane (atom (max 2 (parse-int-safe (get meta "next_pane_id") 2)))
        next-tab (atom (max 2 (parse-int-safe (get meta "next_tab_id") 2)))
        orphans (vec (for [[nm _] by-name :when (not (contains? @known nm))]
                       (let [pid (swap! next-pane inc) tid (swap! next-tab inc)]
                         {"id" (str "t" tid) "name" "restored" "layout" "single"
                          "active_pane" (subs nm 5)
                          "panes" [{"id" (subs nm 5) "cmd" (default-shell) "rows" 24 "cols" 80}]})))
        all-tabs (into tabs orphans)
        ptys (vec (for [t all-tabs p (get t "panes")]
                    {:id (ec.pty/adopt (get by-name (fdstore-name (get p "id"))) (parse-int-safe (get p "pid") 0))}))]
    (reset! *fdstore* (set (map #(subs % 5) (keys by-name))))
    (restore-from-rec! {:meta (assoc meta "tabs" all-tabs
                                     "next_pane_id" (inc @next-pane) "next_tab_id" (inc @next-tab))
                        :ptys ptys})))

(defn restore-from-rec! [rec]
    (let [meta (:meta rec)
          ptys (:ptys rec)
          idx (atom 0)
          restored-rows (max 10 (parse-int-safe (get meta "rows") (:rows @*state*)))
          restored-cols (max 40 (parse-int-safe (get meta "cols") (:cols @*state*)))
          restored-theme (or (get meta "theme") (:theme @*state*))
          restored-active (get meta "active_tab")
          restored-snaps (get meta "snapshots")
          restored-tabs
          (vec
            (map
              (fn [t]
                (let [panes
                      (vec
                        (map
                          (fn [p]
                            (let [i @idx
                                  _ (reset! idx (+ i 1))
                                  rp (nth ptys i)
                                  r (max 1 (parse-int-safe (get p "rows") 24))
                                  c (max 1 (parse-int-safe (get p "cols") 80))
                                  vt-id (ec.vt/new r c)
                                  was-alt? (boolean (get p "alt_screen"))
                                  was-mt? (boolean (get p "mouse_tracking"))
                                  vp-ansi (str (or (get p "vp_ansi") ""))
                                  snap (str (or (get p "vt_snap") ""))
                                  cur-r (max 0 (parse-int-safe (get p "cursor_row") 0))
                                  cur-c (max 0 (parse-int-safe (get p "cursor_col") 0))
                                  cur-v (if (nil? (get p "cursor_visible")) true (boolean (get p "cursor_visible")))]
                              (when was-alt?
                                (ec.vt/feed vt-id "\u001b[?1049h"))
                              (when was-mt?
                                (ec.vt/feed vt-id "\u001b[?1000h\u001b[?1006h"))
                              (cond
                                (> (count vp-ansi) 0)
                                (do
                                  (ec.vt/feed vt-id vp-ansi)
                                  (ec.vt/feed vt-id (str "\u001b[" (+ cur-r 1) ";" (+ cur-c 1) "H"
                                                         (if cur-v "\u001b[?25h" "\u001b[?25l"))))
                                (> (count snap) 0)
                                (ec.vt/feed vt-id snap))
                              {:id (get p "id")
                               :task-id (get p "task_id")
                               :pty-id (:id rp)
                               :pid (parse-int-safe (get p "pid") 0)
                               :vt-id vt-id
                               :cmd (or (get p "cmd") (default-shell))
                               :args (or (get p "args") [])
                               :cwd (or (get p "cwd") (ec.sys/cwd))
                               :harness (or (get p "harness") "shell")
                               :project (or (get p "project") "")
                               :title (or (get p "title") "")
                               :state (or (get p "state") "idle") :exit (get p "exit")
                               :alt-screen (boolean (get p "alt_screen"))
                               :mouse-tracking (boolean (get p "mouse_tracking"))
                               :rect {:top 2 :left 1 :rows r :cols c}}))
                          (or (get t "panes") [])))]
                  {:id (get t "id")
                   :name (get t "name") :job-id (get t "job_id")
                   :kind :pty
                   :project (get t "project")
                   :harness (get t "harness")
                   :layout (keyword (or (get t "layout") "single"))
                   :panes panes
                   :active-pane (get t "active_pane")
                   :herdr-pane (get t "herdr_pane")
                   :unread false}))
              (or (get meta "tabs") [])))]
      (when (map? restored-snaps)
        (reset! *snapshots* restored-snaps))
      (let [all-tabs (into (:tabs @*state*) restored-tabs)
            ;; Sessions have no window: a saved session tab comes back staged in Triage.
            has-active? (and (string? restored-active)
                             (some #(and (= (:id %) restored-active)
                                         (or (= (:kind %) :work) (not (some (fn [t] (= (:kind t) :work)) all-tabs))))
                                   all-tabs))]
        (reset! *state*
          (-> @*state*
              (assoc :theme restored-theme)
              (assoc :rows restored-rows)
              (assoc :cols restored-cols)
              (assoc :next-tab-id (max 2 (parse-int-safe (get meta "next_tab_id") 2)))
              (assoc :next-pane-id (max 2 (parse-int-safe (get meta "next_pane_id") 2)))
              (assoc :tabs all-tabs)
              (cond-> has-active? (assoc :active-tab restored-active)))))
      (resize-all-tabs! (:rows @*state*) (:cols @*state*))
      (count ptys)))

;; ── Daemon Main Loop ─────────────────────────────────────────────────────────

(defn spawn-initial-tabs! []
  (let [init-cmd (ec.sys/env "LOOM_MUX_INIT_CMD")
        no-work? (= (ec.sys/env "LOOM_MUX_NO_WORK_TAB") "1")]
    (cond
      (and (string? init-cmd) (> (count init-cmd) 0))
      (create-tab! "Work" "/bin/sh" ["-c" init-cmd] nil true nil nil)

      no-work?
      (create-tab! "Work" (default-shell) [] nil true nil nil)

      :else
      ;; Nothing slow here: an upgrade's handoff waits on this. The inbox is
      ;; warmed and background project discovery starts once the daemon listens.
      (create-work-tab!))))

(defn listen-tcp-retry! [host port]
  (loop [tries 0]
    (let [res (try {:ok true :fd (ec.tcp/listen host port)}
                   (catch e {:ok false :err e}))]
      (if (:ok res)
        (:fd res)
        (if (>= tries 160)
          (throw (:err res))
          (do (ec.runtime.process/sleep 50)
              (recur (+ tries 1))))))))

(defn listen-unix-retry! [sock-path]
  (loop [tries 0]
    (let [res (try {:ok true :fd (ec.unix/listen sock-path)}
                   (catch e {:ok false :err e}))]
      (if (:ok res)
        (:fd res)
        (if (>= tries 20)
          (throw (:err res))
          (do (ec.runtime.process/sleep 50)
              (recur (+ tries 1))))))))

;; ── Keeping panes outside the daemon ─────────────────────────────────────────

(defn- descendants [pid]
  (let [kids (try (vec (keep #(let [n (parse-int-safe % 0)] (when (> n 0) n))
                             (String/split (trim (ec.io.fs/read (str "/proc/" pid "/task/" pid "/children"))) " ")))
                  (catch _ []))]
    (into [pid] (mapcat descendants kids))))

(def *scoped* (atom #{}))

(defn scope-pane!
  "Move a pane started before panes had scopes (still in the daemon's own
   cgroup) into a scope of its own, with every process under it."
  [session pane]
  (let [pid (:pid pane)]
    (when (and (int? pid) (> pid 0) (not (contains? @*scoped* (:id pane))))
      (swap! *scoped* conj (:id pane))
      (let [cg (or (try (ec.io.fs/read (str "/proc/" pid "/cgroup")) (catch _ nil)) "")
            mine (or (try (ec.io.fs/read "/proc/self/cgroup") (catch _ nil)) "")]
        ;; Still in the daemon's own cgroup: the unit would take it down with us.
        (when (and (> (count mine) 0) (= (trim cg) (trim mine)))
          (let [pids (descendants pid)]
            (try
              (ec.sys/cmd "busctl"
                (into ["--user" "call" "org.freedesktop.systemd1" "/org/freedesktop/systemd1"
                       "org.freedesktop.systemd1.Manager" "StartTransientUnit" "ssa(sv)a(sa(sv))"
                       (str "loom-" session "-" (:id pane) "-" (now-ms) ".scope") "fail" "2"
                       "PIDs" "au" (str (count pids))]
                      (concat (map str pids) ["CollectMode" "s" "inactive-or-failed" "0"])))
              (catch _ nil))))))))

(def *fdstore-at* (atom 0))

(defn maybe-sync-fdstore!
  "Keep the fd store and its pane record equal to the live panes: deposit
   new or handed-over PTYs, remove closed ones, record what a successor needs."
  []
  (when (and (supervised?) (> (- (now-ms) @*fdstore-at*) 2000))
    (reset! *fdstore-at* (now-ms))
    (let [session (:session @*state*)
          {:keys [panes meta]} (session-meta false)
          live (set (map :id panes))]
      (doseq [p panes]
        (scope-pane! session p)
        (when-not (contains? @*fdstore* (:id p)) (fdstore-put! p)))
      (doseq [id @*fdstore* :when (not (contains? live id))]
        (fdstore-drop! id))
      (let [txt (ec.data.codec.json/encode meta)]
        (when (not= txt @*fdstore-meta*)
          (ec.io.fs/write (fdstore-meta-path session) txt)
          (reset! *fdstore-meta* txt))))))

;; ── New version ─────────────────────────────────────────────────────────────
;; A deploy swaps the /etc/static link, so an inotify watch on /etc wakes the
;; event loop when a new loom-mux may be installed; nothing polls. The check
;; compares the installed binary with the one this daemon runs (the unit's
;; .gen file). A hot patch runs from a wrapper outside the store; it counts as
;; outdated only once the installed binary changes after this daemon started.

(def *version-watch-fd* (atom nil))
(def *version-check-at* (atom nil))     ;; when to re-check, debounced after events
(def *installed-at-boot* (atom nil))
(def *update-available* (atom nil))     ;; installed binary path, when newer than ours

(defn installed-loom-bin []
  (let [link (str "/etc/profiles/per-user/" (env-or "USER" "") "/bin/loom-mux")
        r (try (ec.sys/cmd "readlink" ["-f" link]) (catch _ nil))
        out (when (and (vector? r) (= (nth r 1) 0)) (trim (str (first r))))]
    (when (and out (> (count out) 0)) out)))

(defn running-loom-bin []
  (let [gen (str (parent-dir (socket-path-for (:session @*state*))) "/" (:session @*state*) ".gen")
        txt (try (ec.io.fs/read gen) (catch _ nil))]
    (when (string? txt)
      (let [l (trim (first (String/split txt "\n")))]
        (when (> (count l) 0) l)))))

(defn check-loom-version! []
  (reset! *version-check-at* nil)
  (let [inst (installed-loom-bin)
        run (running-loom-bin)
        outdated? (and inst run (not= inst run)
                       (or (starts-with? run "/nix/store/")
                           (not= inst @*installed-at-boot*)))
        was @*update-available*]
    (reset! *update-available* (when outdated? inst))
    (when (and outdated? (not= was inst))
      (emit-hook! :on-watchdog {:reason "loom-update" :message "A new loom is installed" :ts (now-ms)})
      (compose-and-send-frame! true))
    (when (and (not outdated?) was)
      (compose-and-send-frame! true))
    @*update-available*))

(defn start-version-watch! []
  (reset! *installed-at-boot* (installed-loom-bin))
  (let [fd (try (ec.os/inotify-init) (catch _ nil))]
    (when (int? fd)
      ;; IN_CREATE | IN_MOVED_TO: activation renames a fresh /etc/static into place.
      (if (int? (try (ec.os/inotify-watch fd "/etc" 384) (catch _ nil)))
        (reset! *version-watch-fd* fd)
        (try (ec.os/close-fd fd) (catch _ nil)))))
  ;; The unit records the running binary only after a handoff completes.
  (reset! *version-check-at* (+ (now-ms) 5000)))

(defn on-version-watch-ready! []
  (try (ec.os/inotify-drain @*version-watch-fd*) (catch _ nil))
  (when (nil? @*version-check-at*)
    (reset! *version-check-at* (+ (now-ms) 1500))))

(defn maybe-check-loom-version! []
  (let [at @*version-check-at*]
    (when (and at (>= (now-ms) at))
      (check-loom-version!))))

(defn upgrade-loom!
  "Hand every pane to the installed loom. The reload runs detached: the
   handoff needs this loop to keep answering."
  []
  (ec.sys/cmd "sh" ["-c" "systemctl --user reload --no-block loom-mux.service >/dev/null 2>&1 </dev/null &"])
  (set-status-msg! "Loading the new loom…")
  {:ok true :upgrading true :to @*update-available*})

(defn setup-preview []
  (let [tools (or (:tools @*providers*) {"git" "git" "gh" "gh" "codex" "codex" "claude" "claude-code"
                                          "agy" nil "gemini" "gemini-cli" "opencode" "opencode"})
        missing (vec (filter #(not (ec.sys/find-exec %)) (keys tools)))
        packages (vec (keep #(let [pkg (get tools %)] (when (and pkg (re-matches #"[A-Za-z0-9_.-]+" pkg))
                                                          (str "nixpkgs#" pkg))) missing))]
    {:missing missing :suggested (when (seq packages) (str "nix shell " (join " " packages)))
     :model (if (seq (:base-url (harness/default-provider))) "configured" "titles off: no model")}))

(defn loom-doctor []
  (let [st @*state*
        panes (vec (mapcat :panes (filter #(not= (:kind %) :work) (:tabs st))))]
    {:ok true
     :init @*init-status* :tools (setup-preview)
     :ns (ec.env/current-ns)
     :running (running-loom-bin)
     :installed (installed-loom-bin)
     :update_available (some? @*update-available*)
     :version_watch (some? @*version-watch-fd*)
     :supervised (boolean (supervised?))
     :notify_socket (some? (ec.sys/env "NOTIFY_SOCKET"))
     :panes (count panes)
     :fdstore (count @*fdstore*)
     :scoped (count @*scoped*)
     :restart_safe (and (boolean (supervised?)) (every? #(contains? @*fdstore* (:id %)) panes))}))

;; Native run interprets loops containing try. Expand the poll loop once
;; so doseq and cond-> do not intern fresh temporary symbols every turn.
(defmacro daemon-loop [& body]
  (ec.env/macroexpand-all (list* 'loop [] body)))

(defn run-daemon! [session theme web-port handoff-sock]
  (let [sock-path (socket-path-for session)
        wport (or web-port (let [ep (ec.sys/env "LOOM_MUX_WEB_PORT")] (when (and ep (> (count ep) 0)) (parse-int-safe ep 0))))]
    (reset! *boot-id* (try (let [parts (String/split (trim (ec.io.fs/read "/proc/self/stat")) " ")] (str (first parts) "-" (nth parts 21))) (catch _ (str (now-ms)))))
    (when-not (seq handoff-sock) (claim-owner! (str sock-path ".owner") false))
    ;; Before anything records, set the previous generation's session record
    ;; aside: what it lists and is not running now is what `rescue` reopens.
    (try (rescue/archive-previous! session @*boot-id*) (catch _ nil))
    (ec.io.fs/mkdir-p (parent-dir sock-path))
    (reset! *state* (assoc (initial-state session theme 40 120) :http-fds {} :handed-off false))
    (register-builtin-commands!)
        (register-builtin-prompts!)
        (register-builtin-watchdogs!)
        (when (and (int? wport) (> wport 0)) (reset! *web-port* wport))
        (load-triage-state!)
        (load-grants-state!)
        (load-peers-state!)
    (load-user-init! (seq handoff-sock))
    (spawn-initial-tabs!)
    (if (and (string? handoff-sock) (> (count handoff-sock) 0))
      (do (restore-from-handoff! handoff-sock)
          (claim-owner! (str sock-path ".owner") true)
          (claim-scheduler! true)
          (when @stellar.core.jobs/*agenda-file* (stellar.core.jobs/load-runs!)))
      (let [got (try (ec.sd/listen-fds) (catch _ []))]
        (when (seq got) (restore-from-fdstore! session got))))
    (prism/begin! @*boot-id*
      (when (and (= "1" (ec.sys/env "STELLAR")) (not= "1" (ec.sys/env "STELLAR_CLEAN")))
        (str (parent-dir (user-init-path)) "/prism/preferences.ec.org"))
      (prism-current) install-display!)
    (try (announce-rescue!) (catch _ nil))
    (let [lfd (listen-unix-retry! sock-path)
          hfd (when (and (int? wport) (> wport 0))
                (listen-tcp-retry! (env-or "LOOM_MUX_WEB_HOST" "127.0.0.1") wport))]
      (reset! *state* (assoc @*state* :listen-fd lfd :http-listen-fd hfd))
      (when (work-tab @*state*) (try (start-project-scan!) (catch _ nil)))
      (try (refresh-messages!) (catch _ nil))
      (when-not (= "1" (ec.sys/env "STELLAR")) (try (start-version-watch!) (catch _ nil)))
      (daemon-loop
        (let [st @*state*]
          (if (not (:running st))
            (do (when-let [clfd (:listen-fd st)] (try (ec.unix/close clfd) (catch _ nil)))
                (when-let [chfd (:http-listen-fd st)] (try (ec.unix/close chfd) (catch _ nil)))
                (doseq [sfd (keys @*tailnet-streams*)] (close-tailnet-stream! sfd))
                (when (not (:handed-off st))
                  (try (ec.io.fs/rm sock-path) (catch _ nil)))
                :stopped)
            (let [cur-lfd (:listen-fd st)
                  cur-hfd (:http-listen-fd st)
                  pty-ids (vec (mapcat #(map :pty-id (:panes %)) (:tabs st)))
                  cfd (:client-fd st)
                  rpc-list (vec (keys (:rpc-fds st)))
                  http-list (vec (keys (or (:http-fds st) {})))
                  stream-list (vec (keys @*tailnet-streams*))
                  harness-fds (harness/pending-fds)
                  vw-fd @*version-watch-fd*
                  codex-fds (codex-watch/pending-fds)
                  extra-fds (cond-> []
                              (some? vw-fd) (conj vw-fd)
                              (some? cur-lfd) (conj cur-lfd)
                              (some? cur-hfd) (conj cur-hfd)
                              (some? cfd) (conj cfd)
                              (> (count rpc-list) 0) (into rpc-list)
                              (> (count http-list) 0) (into http-list)
                              (> (count stream-list) 0) (into stream-list)
                              (> (count harness-fds) 0) (into harness-fds)
                              (> (count codex-fds) 0) (into codex-fds))
                  wait-ms (work-poll-ms @*work-paint* (ec.lang.time/monotonic :millisecond))
                  ev (ec.pty/poll pty-ids extra-fds (if (seq @*proc-pending*) 0 wait-ms))
                  ready-fds (set (:fds ev))]
              ;; 0. Accept & serve non-blocking Mobile/Mesh HTTP connections
              (when (and cur-hfd (contains? ready-fds cur-hfd))
                (loop []
                  (let [nfd (ec.tcp/accept cur-hfd)]
                    (when (some? nfd)
                      (reset! *state* (-> @*state*
                                          (assoc-in [:http-fds nfd] "")
                                          (assoc-in [:http-peers nfd] (try (ec.tcp/peer nfd) (catch _ nil)))))
                      (recur)))))
              (doseq [hcfd http-list]
                (when (contains? ready-fds hcfd)
                  (let [chunk (ec.unix/read hcfd 65536)]
                    (cond
                      (= chunk :eof)
                      (do (ec.unix/close hcfd)
                          (reset! *state* (-> @*state* (update :http-fds dissoc hcfd) (update :http-peers dissoc hcfd))))
                      (some? chunk)
                      (let [merged (str (get-in @*state* [:http-fds hcfd] "") chunk)]
                        (if (http-request-complete? merged)
                          (do (try (handle-http-request! hcfd merged)
                                   (catch e (try (http-respond! hcfd "500 Internal Server Error" "application/json"
                                                                (ec.data.codec.json/encode {:ok false :error (str e)}))
                                                 (catch _ nil))))
                              (reset! *state* (-> @*state* (update :http-fds dissoc hcfd) (update :http-peers dissoc hcfd))))
                          (reset! *state* (assoc-in @*state* [:http-fds hcfd] merged))))))))
              ;; 0b. Reap closed/disconnected Tailnet SSE stream clients
              (doseq [sfd stream-list]
                (when (contains? ready-fds sfd)
                  (let [ch (try (ec.unix/read sfd 1024) (catch _ :eof))]
                    (when (or (= ch :eof) (= ch ""))
                      (close-tailnet-stream! sfd)))))
              ;; 1. Accept new Unix socket connections
              (when (and cur-lfd (contains? ready-fds cur-lfd))
                (loop []
                  (let [nfd (ec.unix/accept cur-lfd)]
                    (when (some? nfd)
                      (reset! *state* (assoc-in @*state* [:rpc-fds nfd] ""))
                      (recur)))))

              ;; 2. Read attached client stream
              (when (and cfd (contains? ready-fds cfd))
                (let [chunk (ec.unix/read cfd 65536)]
                  (cond
                    (= chunk :eof)
                    (do (ec.unix/close cfd)
                        (reset! *state* (assoc @*state* :client-fd nil :client-buf "")))
                    (some? chunk)
                    (try
                      (let [merged (str (:client-buf @*state*) chunk)
                            pr (process-fd-lines! cfd merged true)]
                        (when (and (not (:closed pr)) (= (:client-fd @*state*) cfd))
                          (reset! *state* (assoc @*state* :client-buf (:buf pr)))))
                      ;; One bad keystroke or frame must not take every pane down.
                      (catch e
                        (println "loom-mux: client input failed:" (str e))
                        (reset! *state* (assoc @*state* :client-buf "")))))))

              ;; 3. Read pending RPC connections
              (doseq [rfd rpc-list]
                (when (contains? ready-fds rfd)
                  (let [chunk (ec.unix/read rfd 65536)]
                    (cond
                      (= chunk :eof)
                      (do (ec.unix/close rfd)
                          (reset! *state* (update @*state* :rpc-fds dissoc rfd)))
                      (some? chunk)
                      (try
                        (let [cur-buf (get-in @*state* [:rpc-fds rfd] "")
                              merged (str cur-buf chunk)
                              pr (process-fd-lines! rfd merged false)]
                          (cond
                            (:client? pr)
                            (reset! *state* (assoc @*state* :client-buf (:buf pr)))
                            (:closed pr)
                            (do (ec.unix/close rfd)
                                (reset! *state* (update @*state* :rpc-fds dissoc rfd)))
                            :else
                            (reset! *state* (assoc-in @*state* [:rpc-fds rfd] (:buf pr)))))
                        ;; A failing request answers with its error; the daemon lives on.
                        (catch e
                          (println "loom-mux: request failed:" (str e))
                          (try (send-json-line! rfd {:ok false :error (str e)}) (catch _ nil))
                          (try (ec.unix/close rfd) (catch _ nil))
                          (reset! *state* (update @*state* :rpc-fds dissoc rfd))))))))

              ;; 4. Drain ready PTYs into libghostty-vt
              (drain-ready-ptys! (:ptys ev))
              (doseq [hfd harness-fds]
                (when (contains? ready-fds hfd)
                  (harness/drain-fd! hfd)))
              (doseq [cxfd codex-fds]
                (when (contains? ready-fds cxfd)
                  (try (codex-watch/drain-fd! cxfd (now-ms)) (catch _ nil))))
              (try (finish-project-scan!) (catch _ nil))
              (try (codex-watch/tick! (now-ms)) (catch _ nil))
              (try (bind-codex-activations!) (catch _ nil))
              ;; Renames, sliding rows and fades repaint the rail until they
              ;; settle, including one last frame after a rename finishes.
              (let [anim? (any-anim-active? @*state*)]
                (when anim? (expire-finished-anims!))
                (when (or @*motion-due* anim?)
                  (reset! *motion-due* false)
                  (request-work-paint! true)))
              (try (maybe-flush-work-paint!) (catch _ nil))

              ;; 5. Dwell-debounced Work stage resize + live /proc sync (1Hz) + proactive watchdogs (0.2Hz)
              (try (maybe-flush-stage-resize!) (catch _ nil))
              (try (maybe-refresh-pane-processes!) (catch _ nil))
              (try (maybe-run-watchdogs!) (catch _ nil))
              (try (maybe-record-rescue! false) (catch _ nil))
              (try (maybe-sync-fdstore!) (catch _ nil))
              (try (tick-tailnet-streams!) (catch _ nil))
              (when (and vw-fd (contains? ready-fds vw-fd))
                (try (on-version-watch-ready!) (catch _ nil)))
              (try (maybe-check-loom-version!) (catch _ nil))
              (recur))))))))

;; ── Client, RPC & Capability-Gated MCP Server ────────────────────────────────

(defn ensure-daemon! [session theme]
  (let [sock-path (socket-path-for session)
        fd (ec.unix/try-connect sock-path)]
    (if (some? fd)
      fd
      (let [self-cmd (env-or "LOOM_MUX_BIN" "loom-mux")
            ;; Where the supervised unit exists, start it instead: a daemon
            ;; started here is unsupervised and outlives every later restart.
            ;; The unit serves the default "loom" session only.
            unit? (and (not= "1" (ec.sys/env "STELLAR")) (nil? (ec.sys/env "LOOM_MUX_SOCKET")) (= session (env-or "LOOM_MUX_UNIT_SESSION" "loom")))
            sh-cmd (str "if " (if unit? "systemctl --user cat loom-mux.service >/dev/null 2>&1" "false") "; then"
                        " systemctl --user start --no-block loom-mux.service >/dev/null 2>&1;"
                        " else LOOM_MUX_SESSION=\"$1\" LOOM_MUX_SOCKET=\"$2\" LOOM_TUI_THEME=\"$3\" nohup \"$4\" daemon >/dev/null 2>&1 & fi")]
        (ec.sys/cmd "/bin/sh" ["-c" sh-cmd "stellar" session sock-path (or theme "dark") self-cmd])
        (loop [tries 0]
          (if (>= tries 750)
            (throw (str "loom-mux daemon failed to start at " sock-path))
            (let [c (ec.unix/try-connect sock-path)]
              (if (some? c)
                c
                (do (ec.runtime.process/sleep 40)
                    (recur (+ tries 1)))))))))))

(defn rpc-call! [session payload]
  (let [sock-path (socket-path-for session)
        fd (ec.unix/try-connect sock-path)]
    (if (nil? fd)
      {:ok false :error (str "no running loom-mux daemon at " sock-path)}
      (do
        (send-json-line! fd payload)
        (let [resp (loop [buf "" tries 0]
                     (if (>= tries 1000)
                       {:ok false :error "rpc timeout"}
                       (let [ev (ec.pty/poll [] [fd] 25)]
                         (if (> (count (:fds ev)) 0)
                           (let [chunk (ec.unix/read fd 65536)]
                             (cond
                               (= chunk :eof)
                               (if (> (count (trim buf)) 0)
                                 (try (ec.data.codec.json/decode (trim buf)) (catch _ {:ok false :error "invalid json"}))
                                 {:ok false :error "daemon closed connection"})
                               (some? chunk)
                               (let [merged (str buf chunk)
                                     nl (index-of merged "\n")]
                                 (if (and (some? nl) (>= nl 0))
                                   (try (ec.data.codec.json/decode (trim (subs merged 0 nl)))
                                        (catch _ {:ok false :error "invalid json"}))
                                   (recur merged (+ tries 1))))
                               :else (recur buf (+ tries 1))))
                           (recur buf (+ tries 1))))))]
          (ec.unix/close fd)
          resp)))))

(defn mcp-caps-set []
  (let [raw (env-or "LOOM_MUX_MCP_CAPS" "read")]
    (set (filter #(> (count %) 0) (map trim (String/split raw ","))))))

(defn mcp-tools-manifest [caps]
  (let [all [{:name "loom_mux_status" :cap "read"
              :description "Inspect running Loomux tabs, panes, harnesses, projects, and libghostty-vt backend."
              :inputSchema {:type "object" :properties {}}}
             {:name "loom_mux_peers" :cap "read"
              :description "List connected peer Loomux REPLs, active outgoing grants, discovered workstation teammates, and pending Station Inbox invites."
              :inputSchema {:type "object" :properties {}}}
             {:name "loom_mux_read_pane" :cap "read"
              :description "Read a local or peer pane's screen via libghostty-vt (plain, vt, or html). Pass optional peer name (e.g. 'ahmed') to read a shared peer pane."
              :inputSchema {:type "object" :properties {:target {:type "string"} :peer {:type "string"} :format {:type "string"} :unwrap {:type "boolean"}}}}
             {:name "loom_mux_grep_panes" :cap "read"
              :description "Search across all open local (and connected peer) Loomux terminal buffers for a pattern."
              :inputSchema {:type "object" :required ["pattern"] :properties {:pattern {:type "string"} :mesh {:type "boolean"}}}}
             {:name "loom_mux_send_keys" :cap "write"
              :description "Send input text to a local or shared peer pane PTY."
              :inputSchema {:type "object" :required ["target" "text"] :properties {:target {:type "string"} :peer {:type "string"} :text {:type "string"} :enter {:type "boolean"}}}}
             {:name "loom_mux_new_tab" :cap "layout"
              :description "Spawn a new terminal/agent tab in Loomux."
              :inputSchema {:type "object" :properties {:name {:type "string"} :cmd {:type "string"} :cwd {:type "string"} :project {:type "string"}}}}
             {:name "loom_mux_split" :cap "layout"
              :description "Split the active tab horizontally or vertically."
              :inputSchema {:type "object" :properties {:direction {:type "string"} :cmd {:type "string"} :cwd {:type "string"}}}}
             {:name "loom_mux_eval" :cap "eval"
              :description "Evaluate an Enchant expression inside the live Loomux REPL (local or on a connected peer REPL via optional peer param)."
              :inputSchema {:type "object" :required ["code"] :properties {:code {:type "string"} :peer {:type "string"}}}}
             {:name "loom_mux_mesh_map" :cap "eval"
              :description "Fan out an Enchant expression across local + all connected peer Loomux REPLs simultaneously."
              :inputSchema {:type "object" :required ["code"] :properties {:code {:type "string"}}}}
             {:name "loom_phone_status" :cap "read"
              :description "Inspect paired Android phone peer telemetry (online, battery, local Datom count, offline queue, app version)."
              :inputSchema {:type "object" :properties {}}}
             {:name "loom_phone_notify" :cap "write"
              :description "Send a high-priority notification or custom haptic alert (blocked/urgent/done/alarm) to the paired Android phone."
              :inputSchema {:type "object" :required ["title" "body"] :properties {:title {:type "string"} :body {:type "string"} :haptic {:type "string"}}}}
             {:name "loom_phone_ask" :cap "write"
              :description "Send a biometric/tap approval gate or quick question to the paired Android phone and wait for the user response."
              :inputSchema {:type "object" :required ["title" "prompt"] :properties {:title {:type "string"} :prompt {:type "string"} :biometric {:type "boolean"}}}}
             {:name "loom_phone_capture" :cap "write"
              :description "Ask the user on their paired Android phone to capture a camera photo (e.g. whiteboard) and return the saved workstation image path."
              :inputSchema {:type "object" :properties {:reason {:type "string"}}}}
             {:name "loom_phone_eval" :cap "eval"
              :description "Evaluate an Enchant expression directly on the paired Android phone's on-device libenchant_android.so runtime."
              :inputSchema {:type "object" :required ["code"] :properties {:code {:type "string"}}}}]]
    (vec (map #(dissoc % :cap) (filter #(contains? caps (:cap %)) all)))))

(defn mcp-handle-tool-call [session caps tname targs]
  (let [req-cap (cond
                  (or (= tname "loom_mux_status") (= tname "loom_mux_peers") (= tname "loom_mux_read_pane") (= tname "loom_mux_grep_panes") (= tname "loom_phone_status")) "read"
                  (or (= tname "loom_mux_send_keys") (= tname "loom_phone_notify") (= tname "loom_phone_ask") (= tname "loom_phone_capture")) "write"
                  (or (= tname "loom_mux_new_tab") (= tname "loom_mux_split")) "layout"
                  (or (= tname "loom_mux_eval") (= tname "loom_mux_mesh_map") (= tname "loom_phone_eval")) "eval"
                  :else "unknown")]
    (if (not (contains? caps req-cap))
      {:isError true :content [{:type "text" :text (str "capability denied: " tname " requires '" req-cap "' in LOOM_MUX_MCP_CAPS")}]}
      (let [peer (get targs "peer")
            has-peer? (and (string? peer) (> (count peer) 0) (not= peer "local"))
            resp (cond
                   (= tname "loom_mux_status") (rpc-call! session {:op "status"})
                   (= tname "loom_mux_peers") (rpc-call! session {:op "grant-list"})
                   (= tname "loom_mux_read_pane")
                   (if has-peer?
                     (rpc-call! session {:op "mesh-read-pane" :peer peer :target (get targs "target") :format (or (get targs "format") "plain") :unwrap (boolean (get targs "unwrap"))})
                     (rpc-call! session {:op "read-pane" :target (get targs "target") :format (or (get targs "format") "plain") :unwrap (boolean (get targs "unwrap"))}))
                   (= tname "loom_mux_grep_panes")
                   (if (boolean (get targs "mesh"))
                     (rpc-call! session {:op "mesh-grep" :pattern (str (get targs "pattern" ""))})
                     (rpc-call! session {:op "grep-panes" :pattern (str (get targs "pattern" ""))}))
                   (= tname "loom_mux_send_keys")
                   (if has-peer?
                     (rpc-call! session {:op "mesh-send-keys" :peer peer :target (get targs "target") :text (str (get targs "text" "")) :enter (if (nil? (get targs "enter")) true (boolean (get targs "enter")))})
                     (rpc-call! session {:op "send-keys" :target (get targs "target") :text (str (get targs "text" "")) :enter (if (nil? (get targs "enter")) true (boolean (get targs "enter")))}))
                   (= tname "loom_mux_new_tab") (rpc-call! session {:op "new-tab" :name (get targs "name") :cmd (get targs "cmd") :cwd (get targs "cwd") :project (get targs "project")})
                   (= tname "loom_mux_split") (rpc-call! session {:op "split" :direction (or (get targs "direction") "v") :cmd (get targs "cmd") :cwd (get targs "cwd")})
                   (= tname "loom_mux_eval")
                   (if has-peer?
                     (rpc-call! session {:op "mesh-eval" :peer peer :code (str (get targs "code" ""))})
                     (rpc-call! session {:op "eval" :code (str (get targs "code" ""))}))
                   (= tname "loom_mux_mesh_map") (rpc-call! session {:op "mesh-map" :code (str (get targs "code" ""))})
                   (= tname "loom_phone_status") (rpc-call! session {:op "phone-status"})
                   (= tname "loom_phone_notify") (rpc-call! session {:op "phone-call" :phone_op "notify" :payload {:title (str (get targs "title" "Loomux")) :body (str (get targs "body" "")) :haptic (str (or (get targs "haptic") "urgent"))}})
                   (= tname "loom_phone_ask") (rpc-call! session {:op "phone-call" :phone_op "ask" :payload {:title (str (get targs "title" "Approval Required")) :prompt (str (get targs "prompt" "")) :biometric (if (nil? (get targs "biometric")) true (boolean (get targs "biometric")))} :timeout_ms 24000})
                   (= tname "loom_phone_capture") (rpc-call! session {:op "phone-call" :phone_op "capture" :payload {:reason (str (or (get targs "reason") "Capture photo for workstation agent"))} :timeout_ms 24000})
                   (= tname "loom_phone_eval") (rpc-call! session {:op "phone-call" :phone_op "eval" :payload {:code (str (get targs "code" ""))}})
                   :else {:ok false :error (str "unknown tool: " tname)})]
        {:isError (not (boolean (get resp "ok" true)))
         :content [{:type "text" :text (ec.data.codec.json/encode resp)}]}))))

(defn run-mcp-server! [session]
  (let [caps (mcp-caps-set)]
    (loop [buf ""]
      (let [ev (ec.pty/poll [] [0] 100)]
        (if (> (count (:fds ev)) 0)
          (let [chunk (ec.tty/read 65536)]
            (cond
              (= chunk :eof) :done
              (nil? chunk) (recur buf)
              :else
              (let [merged (str buf chunk)
                    rem (loop [s merged]
                          (let [nl (index-of s "\n")]
                            (if (or (nil? nl) (< nl 0))
                              s
                              (let [line (trim (subs s 0 nl))
                                    tail (subs s (+ nl 1) (count s))]
                                (when (> (count line) 0)
                                  (let [req (try (ec.data.codec.json/decode line) (catch _ nil))]
                                    (when (map? req)
                                      (let [id (get req "id")
                                            method (str (get req "method" ""))
                                            params (or (get req "params") {})]
                                        (cond
                                          (= method "initialize")
                                          (ec.tty/write (str (ec.data.codec.json/encode {:jsonrpc "2.0" :id id
                                                                              :result {:protocolVersion "2024-11-05"
                                                                                       :capabilities {:tools {}}
                                                                                       :serverInfo {:name "loom-mux" :version "0.2.0"}}}) "\n"))
                                          (= method "tools/list")
                                          (ec.tty/write (str (ec.data.codec.json/encode {:jsonrpc "2.0" :id id
                                                                              :result {:tools (mcp-tools-manifest caps)}}) "\n"))
                                          (= method "tools/call")
                                          (let [res (mcp-handle-tool-call session caps (str (get params "name" "")) (or (get params "arguments") {}))]
                                            (ec.tty/write (str (ec.data.codec.json/encode {:jsonrpc "2.0" :id id :result res}) "\n")))
                                          (some? id)
                                          (ec.tty/write (str (ec.data.codec.json/encode {:jsonrpc "2.0" :id id
                                                                              :error {:code -32601 :message (str "method not found: " method)}}) "\n")))))))
                                (recur tail)))))]
                (recur rem))))
          (recur buf))))))

(defn reconnect-daemon! [session]
  (let [sock-path (socket-path-for session)]
    (loop [tries 0]
      (if (>= tries 50)
        nil
        (let [c (try (ec.unix/try-connect sock-path) (catch _ nil))]
          (if (some? c)
            c
            (do (ec.runtime.process/sleep 100)
                (recur (+ tries 1)))))))))

(defn run-attach! [session theme focus-work?]
  (let [init-fd (ensure-daemon! session theme)
        fd-ref (atom init-fd)
        sz (ec.tty/size)]
    (ec.tty/raw-enter)
    ;; Ask the terminal to report Esc and modified keys unambiguously (kitty
    ;; keyboard protocol, flag 1) so Shift+Esc differs from Esc; the daemon folds
    ;; the reports back to legacy bytes. Terminals without it ignore this.
    (when (not= (ec.sys/env "LOOM_MUX_KITTY_KEYS") "0") (ec.tty/write "\u001b[>1u"))
    (try
      (send-json-line! @fd-ref {:type "attach"
                                :rows (:rows sz)
                                :cols (:cols sz)
                                :theme theme
                                :work (boolean focus-work?)
                                :stage (= focus-work? :stage)})
      (let [pending-sz (atom nil)
            pending-ts (atom 0)
            last-sz-poll (atom 0)]
      (loop [buf "" last-rows (:rows sz) last-cols (:cols sz)]
        (let [fd @fd-ref
              ev (ec.pty/poll [] [0 fd] 25)
              ready (set (:fds ev))
              sw? (or (:sigwinch ev) (ec.tty/sigwinch?))
              now (now-ms)
              poll-sz? (>= (- now @last-sz-poll) 120)
              _ (when (or sw? poll-sz?)
                  (when poll-sz? (reset! last-sz-poll now))
                  (let [cur-sz (ec.tty/size)]
                    (when (and (> (:rows cur-sz) 0) (> (:cols cur-sz) 0)
                               (or sw?
                                   (not= (:rows cur-sz) last-rows)
                                   (not= (:cols cur-sz) last-cols)))
                      (let [prev-p @pending-sz]
                        (when (or (nil? prev-p)
                                  (not= (:rows cur-sz) (:rows prev-p))
                                  (not= (:cols cur-sz) (:cols prev-p)))
                          (reset! pending-sz cur-sz)
                          (reset! pending-ts now))))))
              flush-sz (let [ps @pending-sz]
                         (when (and (some? ps) (>= (- now @pending-ts) 65))
                           (reset! pending-sz nil)
                           ps))
              new-sz (if (some? flush-sz) flush-sz {:rows last-rows :cols last-cols})]
          (when (and (some? flush-sz)
                     (or (not= (:rows flush-sz) last-rows) (not= (:cols flush-sz) last-cols)))
            (try (send-json-line! fd {:type "resize" :rows (:rows flush-sz) :cols (:cols flush-sz)}) (catch _ nil)))
          (let [stdin-eof?
                (if (contains? ready 0)
                  (let [inp (ec.tty/read 4096)]
                    (cond
                      (= inp :eof) true
                      (some? inp)
                      (do (try (send-json-line! fd {:type "input" :data (ec.io.crypto/b64-encode inp)}) (catch _ nil))
                          false)
                      :else false))
                  false)]
            (if stdin-eof?
              :detached
              (if (contains? ready fd)
                (let [chunk (ec.unix/read fd 262144)]
                  (cond
                    (= chunk :eof)
                    (do
                      (try (ec.unix/close fd) (catch _ nil))
                      (let [nfd (reconnect-daemon! session)]
                        (if (some? nfd)
                          (do
                            (reset! fd-ref nfd)
                            (let [rsz (ec.tty/size)
                                  rr (if (> (:rows rsz) 0) (:rows rsz) (:rows new-sz))
                                  rc (if (> (:cols rsz) 0) (:cols rsz) (:cols new-sz))]
                              (send-json-line! nfd {:type "attach"
                                                    :rows rr
                                                    :cols rc
                                                    :theme theme
                                                    :work false})
                              (recur "" rr rc)))
                          :detached)))
                    (nil? chunk) (recur buf (:rows new-sz) (:cols new-sz))
                    :else
                    (let [merged (str buf chunk)
                          step (loop [rem merged stop? false handoff? false]
                                 (if stop?
                                   {:buf "" :stop? true :handoff? handoff?}
                                   (let [nl (index-of rem "\n")]
                                     (if (or (nil? nl) (< nl 0))
                                       {:buf rem :stop? false :handoff? false}
                                       (let [line (trim (subs rem 0 nl))
                                             rest-s (subs rem (+ nl 1) (count rem))
                                             msg (try (ec.data.codec.json/decode line) (catch _ nil))
                                             t (when (map? msg) (get msg "type"))]
                                         (cond
                                           (= t "frame")
                                           (do
                                             (ec.tty/write (ec.io.crypto/b64-decode (get msg "data" "")))
                                             (recur rest-s false false))
                                           (= t "detached")
                                           {:buf "" :stop? true :handoff? (= (get msg "reason") "handoff")}
                                           :else
                                           (recur rest-s false false)))))))]
                      (cond
                        (:handoff? step)
                        (do
                          (try (ec.unix/close fd) (catch _ nil))
                          (ec.runtime.process/sleep 80)
                          (let [nfd (reconnect-daemon! session)]
                            (if (some? nfd)
                              (do
                                (reset! fd-ref nfd)
                                (send-json-line! nfd {:type "attach"
                                                      :rows (:rows new-sz)
                                                      :cols (:cols new-sz)
                                                      :theme theme
                                                      :work false})
                                (recur "" (:rows new-sz) (:cols new-sz)))
                              :detached)))
                        (:stop? step) :detached
                        :else (recur (:buf step) (:rows new-sz) (:cols new-sz))))))
                (recur buf (:rows new-sz) (:cols new-sz))))))))
      (finally
        (when (not= (ec.sys/env "LOOM_MUX_KITTY_KEYS") "0") (ec.tty/write "\u001b[<u"))
        (ec.tty/raw-exit)
        (try (ec.unix/close @fd-ref) (catch _ nil))))))

;; ── CLI Entrypoint ───────────────────────────────────────────────────────────

(defn parse-cli [argv]
  (loop [i 0 cmd nil session (default-session) theme (env-or "LOOM_TUI_THEME" nil)
         work? false name-opt nil cwd-opt nil herdr-opt nil proj-opt nil fmt-opt "plain"
         unwrap? false focus? true dir-opt "v" enter? true web-port nil handoff-sock nil rest-args []]
    (if (>= i (count argv))
      {:cmd (or cmd "attach") :session session :theme theme :work? work?
       :name name-opt :cwd cwd-opt :herdr-pane herdr-opt :project proj-opt :format fmt-opt
       :unwrap? unwrap? :focus? focus? :direction dir-opt :enter? enter?
       :web-port web-port :handoff-sock handoff-sock :args rest-args}
      (let [a (nth argv i)]
        (cond
          (= a "--")
          {:cmd (or cmd "attach") :session session :theme theme :work? work?
           :name name-opt :cwd cwd-opt :herdr-pane herdr-opt :project proj-opt :format fmt-opt
           :unwrap? unwrap? :focus? focus? :direction dir-opt :enter? enter?
           :web-port web-port :handoff-sock handoff-sock :args (into rest-args (subvec argv (+ i 1)))}
          (and (= a "--session") (< (+ i 1) (count argv)))
          (recur (+ i 2) cmd (nth argv (+ i 1)) theme work? name-opt cwd-opt herdr-opt proj-opt fmt-opt unwrap? focus? dir-opt enter? web-port handoff-sock rest-args)
          (and (= a "--theme") (< (+ i 1) (count argv)))
          (recur (+ i 2) cmd session (nth argv (+ i 1)) work? name-opt cwd-opt herdr-opt proj-opt fmt-opt unwrap? focus? dir-opt enter? web-port handoff-sock rest-args)
          (= a "--work")
          (recur (+ i 1) cmd session theme (if (= work? :stage) :stage true) name-opt cwd-opt herdr-opt proj-opt fmt-opt unwrap? focus? dir-opt enter? web-port handoff-sock rest-args)
          ;; --stage: a Work client that shows only the session (the desktop draws the rail).
          (= a "--stage")
          (recur (+ i 1) cmd session theme :stage name-opt cwd-opt herdr-opt proj-opt fmt-opt unwrap? focus? dir-opt enter? web-port handoff-sock rest-args)
          (and (= a "--name") (< (+ i 1) (count argv)))
          (recur (+ i 2) cmd session theme work? (nth argv (+ i 1)) cwd-opt herdr-opt proj-opt fmt-opt unwrap? focus? dir-opt enter? web-port handoff-sock rest-args)
          (and (= a "--cwd") (< (+ i 1) (count argv)))
          (recur (+ i 2) cmd session theme work? name-opt (nth argv (+ i 1)) herdr-opt proj-opt fmt-opt unwrap? focus? dir-opt enter? web-port handoff-sock rest-args)
          (and (= a "--herdr-pane") (< (+ i 1) (count argv)))
          (recur (+ i 2) cmd session theme work? name-opt cwd-opt (nth argv (+ i 1)) proj-opt fmt-opt unwrap? focus? dir-opt enter? web-port handoff-sock rest-args)
          (and (= a "--project") (< (+ i 1) (count argv)))
          (recur (+ i 2) cmd session theme work? name-opt cwd-opt herdr-opt (nth argv (+ i 1)) fmt-opt unwrap? focus? dir-opt enter? web-port handoff-sock rest-args)
          (and (= a "--format") (< (+ i 1) (count argv)))
          (recur (+ i 2) cmd session theme work? name-opt cwd-opt herdr-opt proj-opt (nth argv (+ i 1)) unwrap? focus? dir-opt enter? web-port handoff-sock rest-args)
          (= a "--unwrap")
          (recur (+ i 1) cmd session theme work? name-opt cwd-opt herdr-opt proj-opt fmt-opt true focus? dir-opt enter? web-port handoff-sock rest-args)
          (= a "--no-focus")
          (recur (+ i 1) cmd session theme work? name-opt cwd-opt herdr-opt proj-opt fmt-opt unwrap? false dir-opt enter? web-port handoff-sock rest-args)
          (= a "--no-enter")
          (recur (+ i 1) cmd session theme work? name-opt cwd-opt herdr-opt proj-opt fmt-opt unwrap? focus? dir-opt false web-port handoff-sock rest-args)
          (and (= a "--web") (< (+ i 1) (count argv)))
          (recur (+ i 2) cmd session theme work? name-opt cwd-opt herdr-opt proj-opt fmt-opt unwrap? focus? dir-opt enter? (parse-int-safe (nth argv (+ i 1)) 7744) handoff-sock rest-args)
          (and (= a "--handoff-recv") (< (+ i 1) (count argv)))
          (recur (+ i 2) cmd session theme work? name-opt cwd-opt herdr-opt proj-opt fmt-opt unwrap? focus? dir-opt enter? web-port (nth argv (+ i 1)) rest-args)
          (or (= a "--h") (= a "--horizontal"))
          (recur (+ i 1) cmd session theme work? name-opt cwd-opt herdr-opt proj-opt fmt-opt unwrap? focus? "h" enter? web-port handoff-sock rest-args)
          (or (= a "--v") (= a "--vertical"))
          (recur (+ i 1) cmd session theme work? name-opt cwd-opt herdr-opt proj-opt fmt-opt unwrap? focus? "v" enter? web-port handoff-sock rest-args)
          (nil? cmd)
          (recur (+ i 1) a session theme work? name-opt cwd-opt herdr-opt proj-opt fmt-opt unwrap? focus? dir-opt enter? web-port handoff-sock rest-args)
          :else
          (recur (+ i 1) cmd session theme work? name-opt cwd-opt herdr-opt proj-opt fmt-opt unwrap? focus? dir-opt enter? web-port handoff-sock (conj rest-args a)))))))

(def rescue-usage
  "Usage: loom-mux rescue [-n|--dry-run] [--scan [MINUTES]] [--from ARCHIVE] [--json]
       loom-mux rescue list

Reopen the Claude/Codex conversations a loom-mux crash or restart killed, each in
a background tab, in its own folder, with its original permission flags.

  (no args)        reopen what the last restart lost (newest unrescued archive)
  -n, --dry-run    show what would be reopened; change nothing
  --scan [MIN]     no record to go by: reopen conversations whose transcript was
                   written in the MIN minutes (default 30) before the daemon
                   started and that are not running now (a guess: use -n first)
  --from ARCHIVE   reopen what ARCHIVE lists and is not running (see `list`)
  list             recorded generations and which were already rescued
  --json           raw daemon reply

Same as Alt+x rescue-sessions in the TUI. Sessions already running anywhere are
never reopened twice; tabs you closed yourself are never in the record.")

(defn- fmt-ms [ms]
  (let [r (try (ec.sys/cmd "date" ["-d" (str "@" (quot (or ms 0) 1000)) "+%F %T"]) (catch _ nil))]
    (trim (str (if (vector? r) (first r) r)))))

(defn run-rescue-cli! [session args]
  (let [flag? (fn [& fs] (some #(contains? (set fs) %) args))
        after (fn [f] (loop [i 0]
                        (cond (>= (+ i 1) (count args)) nil
                              (= f (nth args i)) (nth args (+ i 1))
                              :else (recur (+ i 1)))))
        json? (flag? "--json")]
    (cond
      (flag? "-h" "--help" "help")
      (println rescue-usage)

      (flag? "list")
      (let [r (rpc-call! session {:op "rescue" :list true})
            done (set (or (get r "restored") []))]
        (if json?
          (println (ec.data.codec.json/encode r))
          (do (println (str "Recording: " (get r "recording")))
              (if (empty? (get r "archives"))
                (println "No archived generations yet.")
                (doseq [a (get r "archives")]
                  (println (str "  " (fmt-ms (get a "ts")) "  " (pad-or-trunc (str (get a "sessions") " sessions") 12)
                                "  " (get a "file") (if (contains? done (get a "file")) "  (rescued)" ""))))))))

      :else
      (let [scan (when (flag? "--scan") (let [v (after "--scan")] (if (and v (> (parse-int-safe v 0) 0)) (parse-int-safe v 30) 30)))
            r (rpc-call! session (cond-> {:op "rescue" :dry (boolean (flag? "-n" "--dry-run"))}
                                   (some? scan) (assoc :scan scan)
                                   (some? (after "--from")) (assoc :from (after "--from"))))
            rows (fn [k] (or (get r k) []))
            line (fn [e] (str (pad-or-trunc (str (get e "harness")) 7) (subs (str (get e "id")) 0 (min 8 (count (str (get e "id")))))
                              "  " (pad-or-trunc (str (get e "name")) 28) "  " (get e "cwd")))]
        (cond
          json? (println (ec.data.codec.json/encode r))
          (not (map? r)) (println "loom-mux rescue: no reply from the daemon")
          (some? (get r "error")) (println (str "loom-mux rescue: " (get r "error")))
          :else
          (do
            (when (some? (get r "ts"))
              (println (str (if (some? scan) (str "Transcripts written up to " (fmt-ms (get r "ts")))
                                (str "Restart recorded " (fmt-ms (get r "ts")) " (" (get r "archive") ")"))
                            ": " (get r "running") " still running.")))
            (doseq [e (rows "would")] (println (str "would reopen  " (line e))))
            (doseq [e (rows "reopened")] (println (str "reopened      " (line e))))
            (doseq [e (rows "failed")] (println (str "FAILED        " (line e) "  " (get e "error"))))
            (when (and (empty? (rows "would")) (empty? (rows "reopened")) (empty? (rows "failed")))
              (println (if (some? scan)
                         "Nothing to reopen: no unfinished transcript in that window."
                         "Nothing lost: every recorded session is running. Try `loom-mux rescue --scan` or `loom-mux rescue list`.")))
            (when (seq (rows "failed")) (ec.sys/exit 1))))))))

(defn prism-cli [session args]
  (let [call (fn [argv] (rpc-call! session {:op "prism" :args argv}))
        cmd (first args)
        prompt (join " " (rest args))]
    (try
      (case cmd
        "check" (rpc-call! session (harness/check-session (second args) (ec.sys/cwd) (drop 2 args)))
        "review"
        (let [cwd (ec.sys/cwd)]
          (if (= ["review" "run"] (vec args))
            (let [[_ rc] (ec.sys/cmd "git" ["rev-parse" "--verify" "HEAD"])]
              (when-not (= 0 rc) (throw "Open a Git checkout with at least one commit."))
              (let [opened (mapv #(rpc-call! session (harness/review-session % cwd)) harness/review-plan)]
                {:ok (every? #(get % "ok") opened) :sessions opened}))
            {:ok true :cwd cwd :plan harness/review-plan}))
        "advise"
        (let [result (harness/advise! prompt)]
          (if (:ok result) {:ok true :answer (:ok result)} {:ok false :error "Model unavailable. Check STELLAR_MODEL_URL."}))
        "model"
        (let [snapshot (call ["show"])
              _ (when-not (get snapshot "ok") (throw (get snapshot "error")))
              result (harness/propose-display! prompt (get snapshot "live"))]
          (when-not (:ok result) (throw "Model unavailable or returned invalid JSON. Try stellar prism ask instead."))
          (call ["set" (ec.data.codec.json/encode (:ok result)) (get snapshot "ticket")]))
        (call args))
      (catch e {:ok false :error (str e)}))))

(defn main []
  (let [cli (parse-cli (vec (ec.sys/argv)))
        cmd (:cmd cli)
        session (:session cli)
        theme (:theme cli)
        args (:args cli)]
    (cond
      (= cmd "scan-projects")
      (do (load-triage-state!)
          (let [projects (discover-projects)]
            (println (ec.data.codec.json/encode {:projects projects :activity @*activity-visits*}))))
      (= cmd "daemon")     (run-daemon! session theme (:web-port cli) (:handoff-sock cli))
      (= cmd "snapshots")  (println (ec.data.codec.json/encode (rpc-call! session {:op "snapshots" :target (first args)})))
      (= cmd "handoff-send") (println (ec.data.codec.json/encode (rpc-call! session {:op "handoff-send" :sock (first args)})))
      (= cmd "share")
      (let [grantee (first args)
            rest-a (vec (rest args))
            opts (loop [i 0 acc {:op "grant-create" :grantee grantee :preset "full" :scope "" :notify false}]
                   (if (>= i (count rest-a))
                     acc
                     (let [a (nth rest-a i)]
                       (cond
                         (and (= a "--caps") (< (+ i 1) (count rest-a))) (recur (+ i 2) (assoc acc :caps (nth rest-a (+ i 1))))
                         (and (= a "--preset") (< (+ i 1) (count rest-a))) (recur (+ i 2) (assoc acc :preset (nth rest-a (+ i 1))))
                         (and (= a "--scope") (< (+ i 1) (count rest-a))) (recur (+ i 2) (assoc acc :scope (nth rest-a (+ i 1))))
                         (= a "--notify") (recur (+ i 1) (assoc acc :notify true))
                         :else (recur (+ i 1) acc)))))]
        (println (ec.data.codec.json/encode (rpc-call! session opts))))

      (= cmd "unshare")
      (println (ec.data.codec.json/encode (rpc-call! session {:op "grant-revoke" :grantee (first args)})))

      (= cmd "grants")
      (println (ec.data.codec.json/encode (rpc-call! session {:op "grant-list"})))

      (= cmd "peers")
      (println (ec.data.codec.json/encode (rpc-call! session {:op "grant-list"})))

      (= cmd "connect")
      (let [a0 (first args)]
        (if (and (string? a0) (starts-with? a0 "loomux://peer"))
          (println (ec.data.codec.json/encode (rpc-call! session {:op "peer-connect" :uri a0})))
          (println (ec.data.codec.json/encode (rpc-call! session {:op "peer-connect"
                                                       :name a0
                                                       :host (or (nth args 1 nil) "127.0.0.1")
                                                       :port (parse-int-safe (nth args 2 nil) 7744)
                                                       :token (or (nth args 3 nil) "")})))))

      (= cmd "disconnect")
      (println (ec.data.codec.json/encode (rpc-call! session {:op "peer-remove" :name (first args)})))

      (= cmd "peer-eval")
      (println (ec.data.codec.json/encode (rpc-call! session {:op "mesh-eval" :peer (first args) :code (join " " (rest args))})))

      (= cmd "mesh")
      (let [sub (first args)]
        (cond
          (= sub "add")    (println (ec.data.codec.json/encode (rpc-call! session {:op "mesh-add" :name (nth args 1) :host (nth args 2) :port (parse-int-safe (nth args 3) 7744) :token (nth args 4 nil)})))
          (= sub "eval")   (println (ec.data.codec.json/encode (rpc-call! session {:op "mesh-eval" :peer (nth args 1) :code (join " " (drop 2 args))})))
          (= sub "map")    (println (ec.data.codec.json/encode (rpc-call! session {:op "mesh-map" :code (join " " (drop 1 args))})))
          (= sub "grep")   (println (ec.data.codec.json/encode (rpc-call! session {:op "mesh-grep" :pattern (join " " (drop 1 args))})))
          :else            (println (ec.data.codec.json/encode (rpc-call! session {:op "mesh-status"})))))
      (= cmd "attach")
      (let [target (first args)
            result (when target (rpc-call! session {:op "focus-tab" :tab target}))]
        (if (and target (not (get result "ok")))
          (println (ec.data.codec.json/encode result))
          (run-attach! session theme (:work? cli))))
      (= cmd "mcp")        (run-mcp-server! session)
      (= cmd "mobile")
      (let [u (mobile-connect-url)
            orig (mobile-origin)]
        (println "")
        (println "  LOOMUX ANDROID · SCAN TO INSTALL & PAIR")
        (println "")
        (doseq [l (qr/render-lines u)]
          (println (str "  " l)))
        (println "")
        (println (str "  Connect page : " u))
        (println (str "  Direct APK   : " orig "/loomux.apk"))
        (println (str "  One-tap pair : loomux://pair?url=" orig))
        (println ""))
      (= cmd "backend")    (println (ec.data.codec.json/encode (ec.vt/backend)))
      (= cmd "columns")    (println (ec.data.codec.json/encode (rpc-call! session {:op "open-columns"})))
      (= cmd "status")     (println (ec.data.codec.json/encode (rpc-call! session {:op "status"})))
      (and (= cmd "prism") (= (first args) "connect"))
      (do (ec.unix/close (ensure-daemon! session theme))
          (println (ec.data.codec.json/encode (assoc (prism-cli session ["show"]) "socket" (socket-path-for session)))))
      (= cmd "prism") (let [result (prism-cli session args)]
                          (println (ec.data.codec.json/encode result))
                          (when (= false (get result "ok" (:ok result))) (ec.sys/exit 1)))
      (= cmd "settings") (settings/run! (fn [argv] (rpc-call! session {:op "jobs" :args argv})))
      (= cmd "jobs") (println (ec.data.codec.json/encode (rpc-call! session {:op "jobs" :args args})))
      (= cmd "setup") (println (ec.data.codec.json/encode (setup-preview)))
      (= cmd "doctor")     (println (ec.data.codec.json/encode (rpc-call! session {:op "doctor"})))
      (and (= cmd "upgrade") (= "1" (ec.sys/env "STELLAR"))) (println "Upgrade using your package manager.")
      (= cmd "upgrade")    (let [r (ec.sys/cmd "systemctl" ["--user" "reload" "loom-mux.service"])]
                             (println (ec.data.codec.json/encode {:ok (= (nth r 1) 0) :output (trim (str (first r)))})))
      (or (= cmd "tabs") (= cmd "ls")) (println (ec.data.codec.json/encode (rpc-call! session {:op "tabs"})))
      (= cmd "rescue")     (run-rescue-cli! session args)
      (= cmd "desktop")    (desktop/run-cli! args {:socket (socket-path-for session) :session session})
      (= cmd "prev-tab")   (println (ec.data.codec.json/encode (rpc-call! session {:op "prev-tab"})))
      (= cmd "next-tab")   (println (ec.data.codec.json/encode (rpc-call! session {:op "next-tab"})))
      (= cmd "focus-tab")  (println (ec.data.codec.json/encode (rpc-call! session {:op "focus-tab" :tab (first args)})))
      (and (= cmd "stop") (blank? (first args)))
      (println (ec.data.codec.json/encode {:ok false :error "Specify a tab ID"}))
      (or (= cmd "stop") (= cmd "close-tab")) (println (ec.data.codec.json/encode (rpc-call! session {:op "close-tab" :tab (first args)})))
      (= cmd "rename-tab") (println (ec.data.codec.json/encode (rpc-call! session {:op "rename-tab" :tab (first args) :name (second args)})))
      (= cmd "auto-rename-tab") (println (ec.data.codec.json/encode (rpc-call! session {:op "auto-rename-tab" :tab (first args) :name (second args)})))
      (= cmd "copilot") (println (ec.data.codec.json/encode (rpc-call! session {:op "copilot" :prompt (join " " args)})))
      (= cmd "copilot-run") (println (ec.data.codec.json/encode (rpc-call! session {:op "copilot-run"})))
      (= cmd "reload-init") (println (ec.data.codec.json/encode (rpc-call! session {:op "reload-init"})))
      (and (= cmd "init-config") (= "1" (ec.sys/env "STELLAR_CLEAN"))) (println "Omit --clean to create an init file.")
      (= cmd "init-config") (println (ec.data.codec.json/encode (scaffold-init!)))
      (= cmd "prompt") (println (ec.data.codec.json/encode (rpc-call! session {:op "run-prompt" :id (first args) :target (second args)})))
      (= cmd "peek") (println (ec.data.codec.json/encode (rpc-call! session {:op "peek" :path (first args)})))
      (= cmd "park") (println (ec.data.codec.json/encode (rpc-call! session {:op "set-triage-bucket" :tab_id (first args) :bucket "parked" :note (join " " (drop 1 args))})))
      (= cmd "archive") (println (ec.data.codec.json/encode (rpc-call! session {:op "set-triage-bucket" :tab_id (first args) :bucket "archived"})))
      (= cmd "tm-sync") (println (ec.data.codec.json/encode (rpc-call! session {:op "tm-sync" :tab_id (first args)})))
      (= cmd "phone-status") (println (ec.data.codec.json/encode (rpc-call! session {:op "phone-status"})))
      (= cmd "auto-title") (println (ec.data.codec.json/encode (rpc-call! session {:op "auto-title"})))
      (= cmd "grep")       (println (ec.data.codec.json/encode (rpc-call! session {:op "grep-panes" :pattern (join " " args)})))
      (= cmd "project")    (println (ec.data.codec.json/encode (rpc-call! session {:op "project-filter" :project (first args)})))
      (= cmd "theme")      (println (ec.data.codec.json/encode (rpc-call! session {:op "set-theme" :theme (or (first args) "dark")})))
      (= cmd "eval")       (println (ec.data.codec.json/encode (rpc-call! session {:op "eval" :code (join " " args)})))
      (= cmd "shutdown")   (println (ec.data.codec.json/encode (rpc-call! session {:op "shutdown"})))

      (= cmd "layout")
      (let [sub (first args)
            lname (second args)]
        (cond
          (= sub "save") (println (ec.data.codec.json/encode (rpc-call! session {:op "layout-save" :name lname})))
          (= sub "load") (println (ec.data.codec.json/encode (rpc-call! session {:op "layout-load" :name lname})))
          :else          (println (ec.data.codec.json/encode (rpc-call! session {:op "layout-list"})))))

      (= cmd "agent")
      (let [h (or (first args) "claude")
            dir (or (second args) cwd-opt (ec.sys/cwd))]
        (println (ec.data.codec.json/encode (rpc-call! session {:op "spawn-project" :harness h :path dir :name name-opt :yolo false}))))

      (= cmd "new-tab")
      (let [c (first args)
            a (if (> (count args) 1) (vec (rest args)) [])]
        (println (ec.data.codec.json/encode
                   (rpc-call! session {:op "new-tab" :name (:name cli) :cmd c :args a
                                       :cwd (:cwd cli) :herdr_pane (:herdr-pane cli)
                                       :project (:project cli) :focus (:focus? cli)}))))

      (= cmd "split")
      (let [c (first args)
            a (if (> (count args) 1) (vec (rest args)) [])]
        (println (ec.data.codec.json/encode
                   (rpc-call! session {:op "split" :direction (:direction cli) :cmd c :args a :cwd (:cwd cli)}))))

      (= cmd "send-keys")
      (let [target (first args)
            text (join " " (rest args))]
        (println (ec.data.codec.json/encode
                   (rpc-call! session {:op "send-keys" :target target :text text :enter (:enter? cli)}))))

      (= cmd "read-pane")
      (println (ec.data.codec.json/encode
                 (rpc-call! session {:op "read-pane" :target (first args) :format (:format cli) :unwrap (:unwrap? cli)})))

      :else
      (do
        (println "Usage: loom-mux <daemon|attach|mcp|status|doctor|upgrade|rescue|tabs|new-tab|focus-tab|prev-tab|next-tab|close-tab|rename-tab|split|send-keys|read-pane|grep|project|layout|theme|eval|shutdown|backend>")
        (ec.sys/exit 2)))))

(main)
