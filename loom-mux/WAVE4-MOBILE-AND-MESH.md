# Wave 4 — Superseding Herdr, the Exquisite Mobile Harness & Multi-Host Mesh

## 1. Understanding the True Nature of What Herdr Solved

Before replacing Herdr, we have to be honest about *why* Herdr existed in the first place. Herdr was never "just another tmux":

1. **Durable Agent PTY Ownership:** Agents (`agy`, `claude`, `codex`, `opencode`, `gemini`) had to survive SSH drops, laptop sleeps, NixOS rebuilds, and multiplexer restarts without losing a single shell or conversation.
2. **Decoupled Viewport Geometry:** A phone screen (42×30) and a desktop ultrawide (220×64) cannot share a single coupled terminal size without destroying layouts or mangling diffs.
3. **Structured Agent Lifecycle (`idle` / `working` / `blocked` / `done`):** Users don't want to tail 12 raw terminal streams — they want to know *which 2 agents need a decision right now*.
4. **Zero-Drop Upgrades (`herdr update --handoff`):** Upgrading the multiplexer binary should pass live PTY file descriptors over `SCM_RIGHTS` in microseconds instead of killing running work.

---

## 2. What Unifying into One Enchant + `libghostty-vt` Process Unlocks

Because **Loomux** owns the PTYs, the `libghostty-vt` SIMD terminal state, the Station inbox cache, the project constellation, and the Enchant runtime in **one single process**, entire categories of experiences that were architecturally impossible before become trivial:

### A. The Exquisite Mobile Harness Experience
**Design principle:** *Beginner-simple on first open; expert-delight one gesture deeper.*

1. **Zero-Terminal Entry (Beginner-Simple Card Deck):**
   - Open the mobile app / browser (`loom-mux --web` via Enchant `ec.live-dom` + `ec.ws-hub`).
   - You do **not** land in a cramped 40-column SSH screen. You land in a calm, native-feeling **Attention Deck**:
     - Top pills: `2 Needs You` · `3 Running` · `1 Done` · `Inbox`.
     - Each card shows: **Project + Harness badge** (`backdesk · Claude`), **what it's asking** (clean unwrapped `libghostty-vt` semantic extract — never wrapped mid-word!), and **large thumb-friendly actions**: `Approve`, `Reject`, `Reply` (with voice-to-text!), or `Peek Live Terminal`.
     - Swipe right = Approve & advance; swipe left = Snooze / Reject.

2. **One-Tap Zoom into Full `libghostty-vt` Live Stream (Expert-Delight):**
   - Tap any card to zoom seamlessly into the live terminal rendered directly from **`libghostty-vt`'s built-in `:html` formatter** (`ghostty_formatter_format_alloc(HTML)`) over incremental `O(|delta|)` WebSocket patches — full 24-bit colors, crisp diffs, zero ANSI-to-JS reimplementation!
   - **Independent Mobile Viewport / Reflow:** Because `libghostty-vt` owns the scrollback and reflow engine, the mobile head can read unwrapped semantic turns OR view a mobile-reflowed slice *without* shrinking the desktop ultrawide viewport!
   - **Ergonomic Mobile Keybar:** One-tap `Esc`, `Tab`, `Ctrl+c`, `Alt+a` (Triage), `Alt+p` (Project), and a slide-up **Live REPL Drawer** (`Ctrl+g :`) with saved quick-eval buttons (`(grep-panes "FAIL")`, `(save-layout! "mobile")`).

3. **Ambient Push Notifications & Pocket Continuity:**
   - When an agent hits `▲ blocked` (OSC 9 / harness detector) or finishes a long build while your laptop is closed, Loomux pushes a single actionable notification to your phone/Pocket Harness.
   - Tap Approve on the phone → Loomux writes directly to the PTY → the agent keeps working → when you open your laptop 20 minutes later, the desktop `loom-mux attach` shows the completed turn with zero lost context.

### B. Truly Superseding Herdr (Zero-Drop Durability + Bitemporal History)
- **Zero-Drop `SCM_RIGHTS` Live PTY Handoff (<50 µs):**
  - Already prototyped in `work/loom-mux/silicon/` (`20–32 µs` handoff): when NixOS deploys a new `loom-mux`, Gen-1 freezes `@*state*` + `ec.image` bitemporal log (`ECIMG003`), passes every live PTY master fd over `SCM_RIGHTS` to Gen-2, and exits — **zero killed agents, zero lost scrollback, zero `herdr` daemon needed**.
- **Bitemporal Alt-Screen Time Travel (`ec.image/as-of`):**
  - Every turn boundary, OSC 133 completion, and alt-screen exit commits a lightweight bitemporal Datom snapshot. Scrub back to `as-of` 10 minutes ago on desktop *or* mobile to inspect a diff that Claude/Codex already cleared.
- **Native Resumable Conditions (`ec.workbench`) on Agent Approvals:**
  - Instead of polling a blocked terminal, an agent tool-approval becomes a first-class **condition** in Enchant that can be resumed from Desktop Triage, Mobile Tap, Station Inbox, or REPL (`(resume-approval! :p3 :allow)`).

### C. Multi-Host `ec.cluster` Mesh (Laptop ↔ Work Station ↔ GPU Box)
- Already prototyped in `work/loom-mux/ec/proto05_cluster_mesh_and_chaos_proof.ec`:
  - Tab 1: Local Work Triage Deck (aggregates blocked agents across *all* machines!).
  - Tab 2: Local laptop shell.
  - Tab 3: `work` station Claude agent.
  - Tab 4: GPU box training run.
- One unified tab bar, one `(grep-panes "OOM")` across every machine, one mobile harness controlling your entire personal compute fabric.

---

## 3. Native integration

| Capability | Loomux implementation |
|---|---|
| Mobile card triage with live color diffs | `libghostty-vt` HTML, Enchant `ec.live-dom`, and the Station inbox |
| Desktop and phone attach | Independent views over the shared terminal state |
| Cross-pane search and reactive hooks | In-process terminal grids and Enchant hooks |
| Message dispatch to an agent | Station threads, projects, and panes linked in the native daemon |
| Agent MCP | In-process JSON-RPC with scoped capabilities |
