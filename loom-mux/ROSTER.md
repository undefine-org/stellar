# Loomux Extensibility Platform & Wave 2–3 Feature Roster

Loomux is designed as an **Emacs-meets-IntelliJ** living Enchant platform. Every subsystem lives in one Enchant Native process and is extensible from `~/.config/loom-mux/init.ec` or live inside the running multiplexer via **`Ctrl+g :`** (REPL overlay) and **`Alt+x` / `Ctrl+g P`** (fuzzy Command Palette).

---

## 1. Core Extension APIs (Available Today in `init.ec` & Live REPL)

| Primitive | Purpose | Example |
|---|---|---|
| `(def-command! :id {:doc :key :category :fn})` | Register a discoverable command in the `Alt+x` Command Palette | `(def-command! :my-cmd {:doc "..." :fn #(create-tab! ...)})` |
| `(def-hook! :event :hook-id (fn [payload] ...))` | React to mux lifecycle events (`:on-tab-create`, `:on-tab-close`, `:on-pane-output`, `:on-pane-state-change`, `:on-osc-event`, `:on-client-attach`, `:on-client-detach`) | `(def-hook! :on-pane-state-change :alert ...)` |
| `(def-detector! :id (fn [pane tail-text] ...))` | Add/override harness prompt & state detection (`"blocked"`, `"done"`, `"working"`, `"stuck"`) | `(def-detector! :my-tool ...)` |
| `(bind-key! key-seq :cmd-id)` | Bind any key sequence to a registered command | `(bind-key! "\u001bg" :my-cmd)` |
| `(def-work-view! :id {:title :key :render :handle-key})` | Register custom sub-views in the native Work tab | `(def-work-view! :builds ...)` |
| `(*tabs*)`, `(*tab*)`, `(*pane*)`, `(*projects*)`, `(*messages*)` | Live read access to active state | `(count (*tabs*))` |
| `(pane-text ref)`, `(grep-panes "pat")`, `(send! ref text)` | Live `libghostty-vt` inspection & PTY control | `(grep-panes "ERROR")` |
| `(save-layout! "name")`, `(load-layout! "name")` | Persist & restore multi-tab/multi-pane project layouts | `(save-layout! "dev")` |

### Already Shipped from Wave 3
- **Capability-Gated MCP Server (`loom-mux mcp`):** JSON-RPC 2.0 stdio server with fail-closed `LOOM_MUX_MCP_CAPS` (default `read`; opt-in `read,write,layout,eval`).
- **Project-Scoped Tab Bar (`Alt+p` / `loom-mux project <name>`):** Filter the top tab bar by active project while keeping Tab 1 (`Work`) always reachable.
- **Saved Layouts (`loom-mux layout save|load|list`):** Stored in `~/.config/loom-mux/layouts/<name>.json`.

---

## 2. Wave 2 & 3 Feature Roster (User-Implementable via `init.ec`)

Each feature below is on the roadmap and can already be prototyped or customized directly in `~/.config/loom-mux/init.ec` using the primitives above.

### A. Queued Follow-Up Prompts *(Wave 2)*
Hold your next instruction while an agent is `working`, and inject it automatically via bracketed paste the moment the pane transitions to `done` or `idle`:

```clojure
(def *prompt-queue* (atom {}))

(defn queue-prompt! [pane-id text]
  (reset! *prompt-queue* (update @*prompt-queue* pane-id (fnil conj []) text)))

(def-hook! :on-pane-state-change :drain-prompt-queue
  (fn [{:keys [pane to]}]
    (when (or (= to "done") (= to "idle"))
      (when-let [q (seq (get @*prompt-queue* pane))]
        (let [next-msg (first q)]
          (reset! *prompt-queue* (assoc @*prompt-queue* pane (vec (rest q))))
          (send! pane (str "\u001b[200~" next-msg "\u001b[201~\r")))))))
```

### B. Pre-Clear Alt-Screen & Turn Snapshots *(Wave 2)*
Keep a bounded ring buffer of `libghostty-vt` plain/VT snapshots whenever a pane completes a turn so diffs never vanish when Claude or Codex clears the alt-screen:

```clojure
(def *turn-snapshots* (atom {}))

(def-hook! :on-pane-state-change :snapshot-turn
  (fn [{:keys [pane to]}]
    (when (or (= to "done") (= to "blocked"))
      (let [snap (pane-text pane)
            prev (get @*turn-snapshots* pane [])
            capped (vec (take-last 10 (conj prev snap)))]
        (reset! *turn-snapshots* (assoc @*turn-snapshots* pane capped))))))
```

### C. 1-Key Cross-Harness Handoff *(Wave 2)*
Escalate from Codex/Agy to Claude (or vice versa) with clean unwrapped `libghostty-vt` context + `git diff`:

```clojure
(def-command! :handoff-to-claude
  {:doc "Escalate current pane's transcript + git diff into a new Claude tab"
   :category :agent
   :fn (fn []
         (when-let [p (*pane*)]
           (let [transcript (pane-text p)
                 cwd (:cwd p)]
             (create-tab! (str "claude·handoff·" (:project p)) "claude" [] cwd true nil
                          {:project (:project p) :harness "claude"})
             (reset! *state* (assoc @*state* :status-msg (str "Handed off " (count transcript) " chars"))))))})
```

### D. Live Companion Diff Pane *(Wave 2)*
Open a synced `git diff --stat` vertical split beside the active agent:

```clojure
(def-command! :companion-diff
  {:doc "Open live git diff companion pane beside current agent"
   :category :agent
   :fn (fn []
         (when-let [p (*pane*)]
           (split-active-tab! :v "/bin/sh"
                              ["-c" "while true; do clear; git status -sb; git diff --stat; sleep 2; done"]
                              (:cwd p))))})
```

### E. Stuck / Loop Detector *(Wave 2)*
Detect repeating error loops in `libghostty-vt` tail text and surface the pane in the Triage Deck as `"stuck"`:

```clojure
(def-detector! :error-loop
  (fn [_pane tail]
    (when (and (contains-ci? tail "rate limit") (contains-ci? tail "retrying"))
      "stuck")))
```

### F. Programmable Approval Policies *(Wave 3)*
Auto-approve safe read-only tool prompts in trusted repos while always escalating writes/deploys to `▲ blocked`:

```clojure
(def-hook! :on-pane-state-change :safe-auto-approve
  (fn [{:keys [pane to]}]
    (when (= to "blocked")
      (let [txt (pane-text pane)]
        (when (and (contains-ci? txt "git status") (not (contains-ci? txt "push")))
          (send! pane "y\r"))))))
```

### G. Parallel Worktree Fan-Out / Compare Mode *(Wave 3)*
Launch two harnesses side-by-side (`vsplit`) in isolated git worktrees on the same task:

```clojure
(def-command! :fanout-claude-codex
  {:doc "Spawn Claude and Codex side-by-side on the current project"
   :category :agent
   :fn (fn []
         (when-let [p (*pane*)]
           (create-tab! (str "compare·" (:project p)) "claude" [] (:cwd p) true nil
                        {:project (:project p) :harness "claude"})
           (split-active-tab! :v "codex" [] (:cwd p))))})
```
