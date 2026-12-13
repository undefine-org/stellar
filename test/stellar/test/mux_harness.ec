;; Pure-Enchant Loomux Scenario Test Harness
;;
;; Manages isolated Loomux daemons, Unix RPC, HTTP Mobile API, MCP JSON-RPC,
;; and real PTY-attached TUI clients (backed by libghostty-vt) with zero Python.

(ns stellar.test.mux-harness)

(def *port-seq* (atom 18400))

(defn next-port! []
  (swap! *port-seq* + 1))

(defn env-or [k fallback]
  (let [v (ec.sys/env k)]
    (if (and (string? v) (> (count v) 0)) v fallback)))

(defn ec-bin []
  (let [ev (ec.sys/env "LOOM_TUI_EC")]
    (if (and (string? ev) (> (count ev) 0))
      ev
      (or (ec.sys/find-exec "enchant-native")
          (ec.sys/find-exec "ec")
          "/nix/store/q5x6dxjayhzhg0qkrh186yhh61zb6iz9-enchant-native-0.1.0-wave8-tco/bin/enchant-native"))))

(defn libghostty-path []
  (env-or "LOOMUX_LIBGHOSTTY_VT"
          "/nix/store/anybc8xz80p3pm28pjw0nkx6js3mdxz0-libghostty-vt-0.1.0-unstable-2026-08-06/lib/libghostty-vt.so"))

(defn loom-mux-dir []
  (env-or "LOOM_MUX_SRC_DIR"
          (str (ec.sys/cwd) "/loom-mux")))

(defn contains-str? [s sub]
  (let [idx (index-of (str (or s "")) (str sub))]
    (and (some? idx) (>= idx 0))))

;; ── Pure-Enchant Unix Socket RPC & HTTP Client ───────────────────────────────

(defn unix-rpc! [sock-path payload]
  (let [fd (ec.unix/connect sock-path)]
    (try
      (ec.unix/write fd (str (ec.data.codec.json/encode payload) "\n"))
      (let [raw (loop [acc "" tries 0]
                  (if (>= tries 120)
                    acc
                    (let [nl (index-of acc "\n")]
                      (if (and (some? nl) (>= nl 0))
                        (subs acc 0 nl)
                        (let [ev (ec.pty/poll [] [fd] 25)]
                          (if (> (count (:fds ev)) 0)
                            (let [ch (ec.unix/read fd 65536)]
                              (cond
                                (= ch :eof) acc
                                (some? ch) (recur (str acc ch) (+ tries 1))
                                :else (recur acc (+ tries 1))))
                            (recur acc (+ tries 1))))))))]
        (try (ec.data.codec.json/decode (trim raw)) (catch _ {:ok false :raw raw})))
      (finally
        (try (ec.unix/close fd) (catch _ nil))))))

(defn http-req-raw [host port method path body-str]
  (let [fd (ec.tcp/connect host port)]
    (try
      (let [req (if (= method "POST")
                  (str "POST " path " HTTP/1.1\r\nHost: " host ":" port
                       "\r\nContent-Type: application/json\r\nContent-Length: " (ec.str/byte-size body-str)
                       "\r\nConnection: close\r\n\r\n" body-str)
                  (str "GET " path " HTTP/1.1\r\nHost: " host ":" port "\r\nConnection: close\r\n\r\n"))]
        (ec.unix/write fd req)
        (let [raw (loop [acc "" tries 0]
                    (if (>= tries 120)
                      acc
                      (let [ev (ec.pty/poll [] [fd] 25)]
                        (if (> (count (:fds ev)) 0)
                          (let [ch (ec.unix/read fd 65536)]
                            (cond
                              (= ch :eof) acc
                              (some? ch) (recur (str acc ch) (+ tries 1))
                              :else (recur acc (+ tries 1))))
                          (recur acc (+ tries 1))))))
              sep (index-of raw "\r\n\r\n")]
          (if (and (some? sep) (>= sep 0))
            (subs raw (+ sep 4) (count raw))
            raw)))
      (finally
        (try (ec.unix/close fd) (catch _ nil))))))

(defn http-get-json [port path]
  (try (ec.data.codec.json/decode (http-req-raw "127.0.0.1" port "GET" path "")) (catch _ nil)))

(defn http-post-json [port path payload]
  (try (ec.data.codec.json/decode (http-req-raw "127.0.0.1" port "POST" path (ec.data.codec.json/encode payload))) (catch _ nil)))

;; ── Isolated Daemon + Real PTY TUI Client Lifecycle ──────────────────────────

(defn setup-env! [opts]
  (let [uid (str (ec.lang.time/system-time :millisecond) "-" (next-port!))
        tmp (str "/tmp/loom-ec-test-" uid)
        lp (str tmp "/lp")
        home-d (str tmp "/home")
        cfg-d (str home-d "/.config/loom-mux")
        sock (str tmp "/loom.sock")
        port (or (:port opts) (next-port!))
        session (or (:session opts) (str "ec-" uid))
        src-dir (loom-mux-dir)]
    (ec.io.fs/mkdir-p (str lp "/stellar"))
    (ec.io.fs/mkdir-p (str lp "/ec"))
    (ec.io.fs/mkdir-p cfg-d)
    (ec.sys/cmd "ln" ["-s" src-dir (str lp "/stellar/core")])
    (ec.sys/cmd "ln" ["-s" (str src-dir "/harness.ec") (str lp "/ec/harness.ec")])
    (when (string? (:init-ec opts))
      (ec.io.fs/write (str cfg-d "/init.ec") (:init-ec opts)))
    (let [env-map {"HOME" home-d
                   "XDG_RUNTIME_DIR" tmp
                   "LOOM_MUX_SOCKET" sock
                   "LOOM_MUX_SESSION" session
                   "LOOMUX_LIBGHOSTTY_VT" (libghostty-path)
                   "LOOM_TUI_EC" (ec-bin)
                   "LOOM_MUX_WEB_HOST" "127.0.0.1"
                   "LOOM_MUX_OWNER_LOOPBACK" "1"
                   "DEEPSEEK_BASE_URL" "http://127.0.0.1:1/disabled"
                   "DEEPSEEK_API_KEY" "offline-test"
                   "PATH" (env-or "PATH" "/run/current-system/sw/bin:/usr/bin:/bin")
                   "LOOM_MUX_INBOX_MOCK" (env-or "LOOM_MUX_INBOX_MOCK" "")
                   "TERM" "xterm-256color"}
          env-map (merge env-map (or (:env opts) {}))
          daemon-proc (ec.pty/spawn
                        (ec-bin)
                        ["--cold" "-p" lp "run" (str src-dir "/loom_mux.ec")
                         "--" "--session" session "--web" (str port) "daemon"]
                        {:rows 40 :cols 120 :env env-map})]
      ;; Wait for Unix socket to appear
      (loop [i 0]
        (when (and (< i 80) (not (ec.io.fs/exists? sock)))
          (ec.runtime.process/sleep 50)
          (recur (+ i 1))))
      (when (not (ec.io.fs/exists? sock))
        (throw (str "Loomux test daemon failed to start on " sock)))
      (ec.runtime.process/sleep 180)
      {:tmp tmp :lp lp :home home-d :sock sock :port port :session session
       :src-dir src-dir :env env-map :daemon daemon-proc
       :tui (atom nil)
       :tui-vt (atom nil)
       :tui-raw (atom "") :gen2 (atom nil)})))

(defn drain-tui! [inst wait-ms]
  (when-let [tp @(:tui inst)]
    (let [deadline (+ (ec.lang.time/monotonic :millisecond) (or wait-ms 120))]
      (loop []
        (let [rem (- deadline (ec.lang.time/monotonic :millisecond))]
          (when (> rem 0)
            (let [ev (ec.pty/poll [(:id tp)] [] (min 25 rem))]
              (if (> (count (:ptys ev)) 0)
                (let [ch (ec.pty/read (:id tp) 65536)]
                  (when (and (some? ch) (not= ch :eof))
                    (swap! (:tui-raw inst) str ch)
                    (when-let [vt @(:tui-vt inst)]
                      (ec.vt/feed vt ch)))
                  (recur))
                (recur)))))))))

(defn attach-tui! [inst rows cols]
  (let [tp (ec.pty/spawn
             (ec-bin)
             ["--cold" "-p" (:lp inst) "run" (str (:src-dir inst) "/loom_mux.ec")
              "--" "attach" "--session" (:session inst) "--theme" "dark"]
             {:rows rows :cols cols :env (:env inst)})
        vt (ec.vt/new rows cols)]
    (reset! (:tui inst) tp)
    (reset! (:tui-vt inst) vt)
    (reset! (:tui-raw inst) "")
    (drain-tui! inst 450)
    {:rows rows :cols cols :pid (:pid tp)}))

(defn resize-tui! [inst rows cols]
  (when-let [tp @(:tui inst)]
    (ec.pty/resize (:id tp) rows cols)
    (when-let [vt @(:tui-vt inst)]
      (ec.vt/resize vt rows cols))))

(defn teardown-env! [inst]
  (try
    (when-let [tp @(:tui inst)]
      (ec.pty/close (:id tp)))
    (catch _ nil))
  (try
    (when-let [vt @(:tui-vt inst)]
      (ec.vt/free vt))
    (catch _ nil))
  (try (unix-rpc! (:sock inst) {:op "shutdown"}) (catch _ nil))
  (ec.runtime.process/sleep 80)
  (try (ec.pty/close (:id (:daemon inst))) (catch _ nil))
  (try (ec.sys/cmd "kill" ["-9" (str (:pid (:daemon inst)))]) (catch _ nil))
  (try (ec.sys/cmd "rm" ["-rf" (:tmp inst)]) (catch _ nil)))

(defn mcp-call! [inst req-map]
  (let [line (str (ec.data.codec.json/encode req-map) "\n")
        sh-cmd (str "printf '%s' " "'" line "' | "
                    "LOOM_MUX_SOCKET='" (:sock inst) "' "
                    "LOOMUX_LIBGHOSTTY_VT='" (libghostty-path) "' "
                    (ec-bin) " --cold -p '" (:lp inst) "' run '" (:src-dir inst) "/loom_mux.ec' -- --session '" (:session inst) "' mcp")
        out (ec.sys/cmd "sh" ["-c" sh-cmd])
        stdout (cond
                 (vector? out) (str (first out))
                 (map? out) (or (:stdout out) (:out out) "")
                 :else (str out))
        last-l (last (filter #(> (count (trim %)) 0) (String/split stdout "\n")))]
    (try (ec.data.codec.json/decode (trim (str last-l))) (catch _ {:error "decode-failed" :raw stdout}))))

;; ── Scenario World Adapter ───────────────────────────────────────────────────

(defn mux-world [opts]
  (let [inst (setup-env! (or opts {}))]
    {:inst inst
     ;; A real terminal consumes frames during a wait. Leaving the PTY
     ;; unread can block a repaint on a full buffer and skew latency tests.
     :wait-ms (fn [ms] (if @(:tui inst) (drain-tui! inst ms) (ec.runtime.process/sleep ms)))
     :act
     (fn [actor action _ctx]
       (let [op (first action)
             args (vec (rest action))]
         (cond
           ;; Daemon / RPC actor
           (= op :rpc)         (unix-rpc! (:sock inst) (first args))
           (= op :new-tab)     (unix-rpc! (:sock inst) (merge {:op "new-tab"} (first args)))
           (= op :focus-tab)   (unix-rpc! (:sock inst) {:op "focus-tab" :tab (first args)})
           (= op :send-keys)   (unix-rpc! (:sock inst) {:op "send-keys" :target (nth args 0) :text (nth args 1) :enter (if (>= (count args) 3) (nth args 2) true)})
           (= op :resize)      (unix-rpc! (:sock inst) {:op "resize" :rows (nth args 0) :cols (nth args 1)})
           (= op :eval)        (http-post-json (:port inst) "/api/action" {:op "eval" :code (first args)})
           (= op :spawn-proj)  (http-post-json (:port inst) "/api/action" (merge {:op "spawn-project"} (first args)))
           (= op :project-flt) (unix-rpc! (:sock inst) {:op "project-filter" :project (first args)})
           (= op :layout-save) (unix-rpc! (:sock inst) {:op "layout-save" :name (first args)})
           (= op :layout-load) (unix-rpc! (:sock inst) {:op "layout-load" :name (first args)})
           (= op :mcp)         (mcp-call! inst (first args))
           (= op :write-file)  (do (ec.io.fs/write (nth args 0) (nth args 1))
                                   (when (nth args 2 false) (ec.sys/cmd "chmod" ["+x" (nth args 0)]))
                                   {:ok true})
           (= op :mkdir-p)     (do (ec.io.fs/mkdir-p (first args)) {:ok true})
           (= op :spawn-gen2)  (let [hsock (first args)
                                     g2 (ec.pty/spawn (ec-bin)
                                          ["--cold" "-p" (:lp inst) "run" (str (:src-dir inst) "/loom_mux.ec")
                                           "--" "--session" (:session inst) "--web" (str (:port inst)) "daemon" "--handoff-recv" hsock]
                                          {:rows 40 :cols 120 :env (:env inst)})]
                                 (reset! (:gen2 inst) g2)
                                 (loop [i 0]
                                   (when (and (< i 80) (not (ec.io.fs/exists? hsock)))
                                     (ec.runtime.process/sleep 40)
                                     (recur (+ i 1))))
                                 {:ok true :pid (:pid g2) :hsock (ec.io.fs/exists? hsock)})
           (= op :wait-sock)   (do (loop [i 0]
                                     (when (and (< i 80) (not (ec.io.fs/exists? (:sock inst))))
                                       (ec.runtime.process/sleep 40)
                                       (recur (+ i 1))))
                                   (ec.runtime.process/sleep 120)
                                   {:ok (ec.io.fs/exists? (:sock inst))})

           ;; Mobile HTTP actor
           (= op :http-action) (http-post-json (:port inst) "/api/action" (first args))
           (= op :http-pane)   (let [p (first args)]
                                 (http-get-json (:port inst)
                                                (str "/api/pane?id=" (:id p)
                                                     "&format=" (or (:format p) "plain")
                                                     (when (:cols p) (str "&cols=" (:cols p)))
                                                     (when (:rows p) (str "&rows=" (:rows p)))
                                                     (when (:mode p) (str "&mode=" (:mode p))))))

           ;; Real PTY-attached TUI actor
           (= op :attach-tui)  (attach-tui! inst (nth args 0) (nth args 1))
           (= op :tui-send)    (do (when-let [tp @(:tui inst)] (ec.pty/write (:id tp) (first args)))
                                   (drain-tui! inst (if (>= (count args) 2) (nth args 1) 180))
                                   {:ok true})
           (= op :tui-resize)  (do (resize-tui! inst (nth args 0) (nth args 1))
                                   (when (and (>= (count args) 3) (nth args 2))
                                     (drain-tui! inst (nth args 2)))
                                   {:ok true})
           (= op :tui-drain)   (do (drain-tui! inst (or (first args) 200)) {:ok true})
           (= op :tui-clear-raw) (do (reset! (:tui-raw inst) "") {:ok true})

           :else (throw (str "Unknown mux-world action: " op " for " actor)))))

     :project
     (fn [actor _ctx]
       (cond
         (= actor :daemon)
         (let [st (unix-rpc! (:sock inst) {:op "status"})]
           {:status st
            :tabs   (or (get st "tabs") [])
            :layouts (unix-rpc! (:sock inst) {:op "layout-list"})
            :tmp    (:tmp inst)})

         (= actor :mobile)
         {:state  (http-get-json (:port inst) "/api/state?local=1")
          :status (http-get-json (:port inst) "/api/status")
          :html   (http-req-raw "127.0.0.1" (:port inst) "GET" "/" "")
          :port   (:port inst)
          :tmp    (:tmp inst)}

         (= actor :tui)
         (do
           (drain-tui! inst 40)
           {:plain (if-let [vt @(:tui-vt inst)] (ec.vt/format vt "plain" false) "")
            :raw   @(:tui-raw inst)
            :tmp   (:tmp inst)})

         :else {:tmp (:tmp inst)}))

     :cleanup
     (fn [] (teardown-env! inst))}))
