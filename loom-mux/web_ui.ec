;; Loomux Native-Feel Mobile & Browser Harness — CARI Loom Paint · Parts · Motifs
;;
;; Agent-first native mobile ergonomics (zero emojis — crisp inline SVG vector icons):
;;   - Structured Agent Feed (`Feed` | `Terminal` segmented switcher):
;;       * Agent sessions (Claude, Agy, Codex, Gemini, OpenCode) open into a calm
;;         structured conversation feed: proportional markdown prose, collapsible
;;         tool disclosure rows, isolated-scroll diff blocks, live activity pill
;;         with Interrupt, anchored Approval Card with real parsed options, and
;;         contextual quick-reply chips.
;;       * One tap switches to raw libghostty-vt `Terminal` mode with selection-safe
;;         polling (never wipes active text selection), font-size controls, and
;;         full mobile keybar.
;;   - Calm Navigation & Gestures:
;;       * Clean 3-button header (Search, Voice, Settings/Tools) + Tab Bar badges
;;       * Swipe-left rows to reveal Park / Archive; swipe-down sheets to dismiss
;;       * Optimistic UI + 4s Undo toast + native haptics on all interactions
;;       * Diff-checked renders + Datom cold-start hydration

(ns stellar.core.web-ui)

;; ── Hiccup Emitter ───────────────────────────────────────────────────────────

(defn- attr-str [attrs]
  (if (or (nil? attrs) (empty? attrs))
    ""
    (join "" (map (fn [[k v]] (if (nil? v) "" (str " " (name k) "=\"" v "\""))) attrs))))

(defn- hiccup->html [node]
  (cond
    (nil? node) ""
    (string? node) node
    (number? node) (str node)
    (vector? node)
    (let [tag (name (first node))
          has-attrs? (and (> (count node) 1) (map? (second node)))
          attrs (if has-attrs? (second node) nil)
          children (if has-attrs? (drop 2 node) (rest node))
          void? (contains? #{"meta" "input" "br" "hr" "link"} tag)]
      (if void?
        (str "<" tag (attr-str attrs) ">")
        (str "<" tag (attr-str attrs) ">" (join "" (map hiccup->html children)) "</" tag ">")))
    :else (str node)))

;; ── Crisp Monochrome Inline SVG Icon Set (Zero Emojis) ───────────────────────

(def ^:private svg-paths
  {:zap           "<polygon points='13 2 3 14 12 14 11 22 21 10 12 10 13 2'/>"
   :inbox         "<polyline points='22 12 16 12 14 15 10 15 8 12 2 12'/><path d='M5.45 5.11 2 12v6a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2v-6l-3.45-6.89A2 2 0 0 0 16.76 4H7.24a2 2 0 0 0-1.79 1.11z'/>"
   :layers        "<polygon points='12 2 2 7 12 12 22 7 12 2'/><polyline points='2 17 12 22 22 17'/><polyline points='2 12 12 17 22 12'/>"
   :search        "<circle cx='11' cy='11' r='8'/><line x1='21' y1='21' x2='16.65' y2='16.65'/>"
   :mic           "<path d='M12 2a3 3 0 0 0-3 3v7a3 3 0 0 0 6 0V5a3 3 0 0 0-3-3Z'/><path d='M19 10v2a7 7 0 0 1-14 0v-2'/><line x1='12' y1='19' x2='12' y2='22'/>"
   :sliders       "<line x1='4' y1='21' x2='4' y2='14'/><line x1='4' y1='10' x2='4' y2='3'/><line x1='12' y1='21' x2='12' y2='12'/><line x1='12' y1='8' x2='12' y2='3'/><line x1='20' y1='21' x2='20' y2='16'/><line x1='20' y1='12' x2='20' y2='3'/><line x1='2' y1='14' x2='6' y2='14'/><line x1='10' y1='8' x2='14' y2='8'/><line x1='18' y1='16' x2='22' y2='16'/>"
   :terminal      "<polyline points='4 17 10 11 4 5'/><line x1='12' y1='19' x2='20' y2='19'/>"
   :message       "<path d='M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z'/>"
   :attach        "<path d='M20 11 11 20a6 6 0 0 1-8-8l10-10a4 4 0 0 1 6 6L9 18a2 2 0 0 1-3-3l9-9'/>"
   :history       "<path d='M3 12a9 9 0 1 0 9-9 9.75 9.75 0 0 0-6.74 2.74L3 8'/><path d='M3 3v5h5'/><path d='M12 7v5l4 2'/>"
   :pause         "<rect x='6' y='4' width='4' height='16'/><rect x='14' y='4' width='4' height='16'/>"
   :play          "<polygon points='5 3 19 12 5 21 5 3'/>"
   :check         "<polyline points='20 6 9 17 4 12'/>"
   :x             "<line x1='18' y1='6' x2='6' y2='18'/><line x1='6' y1='6' x2='18' y2='18'/>"
   :copy          "<rect x='9' y='9' width='13' height='13' rx='2' ry='2'/><path d='M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1'/>"
   :stop          "<rect x='6' y='6' width='12' height='12' rx='2'/>"
   :more "<circle cx='5' cy='12' r='1.2' fill='currentColor'/><circle cx='12' cy='12' r='1.2' fill='currentColor'/><circle cx='19' cy='12' r='1.2' fill='currentColor'/>"
   :chevron-right "<polyline points='9 18 15 12 9 6'/>"
   :chevron-left  "<polyline points='15 18 9 12 15 6'/>"
   :chevron-down  "<polyline points='6 9 12 15 18 9'/>"
   :plus          "<line x1='12' y1='5' x2='12' y2='19'/><line x1='5' y1='12' x2='19' y2='12'/>"
   :send          "<line x1='22' y1='2' x2='11' y2='13'/><polygon points='22 2 15 22 11 13 2 9 22 2'/>"
   :users         "<path d='M17 21v-2a4 4 0 0 0-4-4H5a4 4 0 0 0-4 4v2'/><circle cx='9' cy='7' r='4'/><path d='M23 21v-2a4 4 0 0 0-3-3.87'/><path d='M16 3.13a4 4 0 0 1 0 7.75'/>"
   :file          "<path d='M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z'/><polyline points='14 2 14 8 20 8'/>"
   :lock          "<rect x='3' y='11' width='18' height='11' rx='2' ry='2'/><path d='M7 11V7a5 5 0 0 1 10 0v4'/>"
   :refresh       "<polyline points='23 4 23 10 17 10'/><path d='M20.49 15a9 9 0 1 1-2.12-9.36L23 10'/>"
   :sparkles      "<path d='m12 3-1.9 5.8a2 2 0 0 1-1.3 1.3L3 12l5.8 1.9a2 2 0 0 1 1.3 1.3L12 21l1.9-5.8a2 2 0 0 1 1.3-1.3L21 12l-5.8-1.9a2 2 0 0 1-1.3-1.3L12 3Z'/>"
   :server        "<rect x='2' y='2' width='20' height='8' rx='2' ry='2'/><rect x='2' y='14' width='20' height='8' rx='2' ry='2'/><line x1='6' y1='6' x2='6.01' y2='6'/><line x1='6' y1='18' x2='6.01' y2='18'/>"
   :bell          "<path d='M18 8A6 6 0 0 0 6 8c0 7-3 9-3 9h18s-3-2-3-9'/><path d='M13.73 21a2 2 0 0 1-3.46 0'/>"
   :smartphone    "<rect x='5' y='2' width='14' height='20' rx='2' ry='2'/><line x1='12' y1='18' x2='12.01' y2='18'/>"
   :download      "<path d='M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4'/><polyline points='7 10 12 15 17 10'/><line x1='12' y1='15' x2='12' y2='3'/>"
   :link          "<path d='M10 13a5 5 0 0 0 7.54.54l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71'/><path d='M14 11a5 5 0 0 0-7.54-.54l-3 3a5 5 0 0 0 7.07 7.07l1.71-1.71'/>"
   :globe         "<circle cx='12' cy='12' r='10'/><line x1='2' y1='12' x2='22' y2='12'/><path d='M12 2a15.3 15.3 0 0 1 4 10 15.3 15.3 0 0 1-4 10 15.3 15.3 0 0 1-4-10 15.3 15.3 0 0 1 4-10z'/>"
   :wrench        "<path d='M14.7 6.3a1 1 0 0 0 0 1.4l1.6 1.6a1 1 0 0 0 1.4 0l3.77-3.77a6 6 0 0 1-7.94 7.94l-6.91 6.91a2.12 2.12 0 0 1-3-3l6.91-6.91a6 6 0 0 1 7.94-7.94l-3.76 3.76z'/>"
   :archive       "<polyline points='21 8 21 21 3 21 3 8'/><rect x='1' y='3' width='22' height='5'/><line x1='10' y1='12' x2='14' y2='12'/>"
   :share         "<path d='M4 12v8a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-8'/><polyline points='16 6 12 2 8 6'/><line x1='12' y1='2' x2='12' y2='15'/>"
   :alert         "<path d='M10.29 3.86 1.82 18a2 2 0 0 0 1.71 3h16.94a2 2 0 0 0 1.71-3L13.71 3.86a2 2 0 0 0-3.42 0z'/><line x1='12' y1='9' x2='12' y2='13'/><line x1='12' y1='17' x2='12.01' y2='17'/>"})

(defn- icon-svg [k & [sz]]
  (let [s (or sz 16)
        inner (get svg-paths k "")]
    (str "<svg class='ic' width='" s "' height='" s "' viewBox='0 0 24 24' fill='none' stroke='currentColor' stroke-width='1.85' stroke-linecap='round' stroke-linejoin='round' aria-hidden='true'>" inner "</svg>")))

;; ── Loom Paint: 3 CARI Institute Perceptual Systems ──────────────────────────

(def paint-systems
  {:garden
   {:id "garden" :label "Garden"
    :ground "#f7f7f1" :surface "#fffefa" :raised "#e9eee6" :sunken "#eaece4"
    :frosted "rgba(255,254,250,.95)"
    :ink "#192e27" :ink-2 "#50655b" :ink-3 "#607368"
    :line "#e0e5dc" :line-strong "#c5d0c6"
    :accent "#14654f" :accent-ink "#ffffff" :accent-soft "#dcefe5"
    :success "#216447" :success-ink "#ffffff" :success-soft "#e0efe3"
    :warning "#935014" :warning-ink "#ffffff" :warning-soft "#fbead2"
    :danger "#a83f37" :danger-soft "#fbe5df" :info "#305f93" :violet "#70538e"
    :r-group "20px" :r-ctrl "13px"}

   :cassette-braun
   {:id "cassette-braun" :label "BRAUN"
    :ground "#10100e" :surface "#181815" :raised "#22211d" :sunken "#0b0b09"
    :frosted "rgba(24,24,21,0.88)"
    :ink "#f0eee6" :ink-2 "#9f9c91" :ink-3 "#6b685f"
    :line "rgba(255,252,240,0.08)" :line-strong "rgba(255,252,240,0.16)"
    :accent "#eb5e28" :accent-ink "#120905" :accent-soft "rgba(235,94,40,0.14)"
    :success "#2cc57d" :success-ink "#041c10" :success-soft "rgba(44,197,125,0.14)"
    :warning "#eba228" :warning-ink "#1f1302" :warning-soft "rgba(235,162,40,0.16)"
    :danger "#e64848" :danger-soft "rgba(230,72,72,0.14)" :info "#4fa3e3" :violet "#a78bfa"
    :r-group "14px" :r-ctrl "10px"}

   :y2k-silver
   {:id "y2k-silver" :label "Y2K"
    :ground "#e8edf4" :surface "#ffffff" :raised "#f4f7fb" :sunken "#dce3ee"
    :frosted "rgba(255,255,255,0.88)"
    :ink "#0f172a" :ink-2 "#475569" :ink-3 "#8292a6"
    :line "rgba(15,23,42,0.08)" :line-strong "rgba(15,23,42,0.16)"
    :accent "#2563eb" :accent-ink "#ffffff" :accent-soft "rgba(37,99,235,0.11)"
    :success "#16a34a" :success-ink "#ffffff" :success-soft "rgba(22,163,74,0.11)"
    :warning "#d97706" :warning-ink "#ffffff" :warning-soft "rgba(217,119,6,0.13)"
    :danger "#dc2626" :danger-soft "rgba(220,38,38,0.11)" :info "#0284c7" :violet "#7c3aed"
    :r-group "16px" :r-ctrl "11px"}

   :frutiger-aero
   {:id "frutiger-aero" :label "AERO"
    :ground "#081922" :surface "#0e2634" :raised "#153648" :sunken "#051118"
    :frosted "rgba(14,38,52,0.88)"
    :ink "#eef8fc" :ink-2 "#97c0d2" :ink-3 "#5f8ca0"
    :line "rgba(186,230,253,0.10)" :line-strong "rgba(186,230,253,0.20)"
    :accent "#22d3ee" :accent-ink "#042329" :accent-soft "rgba(34,211,238,0.14)"
    :success "#34d399" :success-ink "#042317" :success-soft "rgba(52,211,153,0.14)"
    :warning "#fbbf24" :warning-ink "#241602" :warning-soft "rgba(251,191,36,0.16)"
    :danger "#fb7185" :danger-soft "rgba(251,113,133,0.14)" :info "#38bdf8" :violet "#c084fc"
    :r-group "18px" :r-ctrl "12px"}})

(defn- paint-css-vars [sys]
  (str "[data-system='" (:id sys) "']{"
       "--ground:" (:ground sys) ";--surface:" (:surface sys) ";--raised:" (:raised sys) ";--sunken:" (:sunken sys) ";"
       "--frosted:" (:frosted sys) ";--ink:" (:ink sys) ";--ink-2:" (:ink-2 sys) ";--ink-3:" (:ink-3 sys) ";"
       "--line:" (:line sys) ";--line-strong:" (:line-strong sys) ";"
       "--accent:" (:accent sys) ";--accent-ink:" (:accent-ink sys) ";--accent-soft:" (:accent-soft sys) ";"
       "--success:" (:success sys) ";--success-ink:" (:success-ink sys) ";--success-soft:" (:success-soft sys) ";"
       "--warning:" (:warning sys) ";--warning-ink:" (:warning-ink sys) ";--warning-soft:" (:warning-soft sys) ";"
       "--danger:" (:danger sys) ";--danger-soft:" (:danger-soft sys) ";--info:" (:info sys) ";--violet:" (:violet sys) ";"
       "--r-group:" (:r-group sys) ";--r-ctrl:" (:r-ctrl sys) ";}"))

;; Keep the system key stable when the phone switches appearance.
(def ^:private garden-night
  (merge (:garden paint-systems)
    {:ground "#101a17" :surface "#192520" :raised "#263831" :sunken "#0e1613"
     :frosted "rgba(25,37,32,.95)"
     :ink "#f0f3e9" :ink-2 "#bbccc1" :ink-3 "#98aea1"
     :line "#2b3c34" :line-strong "#43594e"
     :accent "#92dfbb" :accent-ink "#102b21" :accent-soft "#234637"
     :success "#90dfac" :success-ink "#102b21" :success-soft "#213e2e"
     :warning "#f4bf7c" :warning-ink "#362307" :warning-soft "#49331d"
     :danger "#ff9a90" :danger-soft "#472827" :info "#99c7ff" :violet "#c4acf4"}))

(def ^:private loom-css
  (str
    "*{box-sizing:border-box;-webkit-tap-highlight-color:transparent;}"
    (paint-css-vars (:garden paint-systems))
    "@media(prefers-color-scheme:dark){" (paint-css-vars garden-night) "}"
    (paint-css-vars (:cassette-braun paint-systems))
    (paint-css-vars (:y2k-silver paint-systems))
    (paint-css-vars (:frutiger-aero paint-systems))
    "html,body{margin:0;padding:0;background:var(--ground);color:var(--ink);"
    "font-family:-apple-system,BlinkMacSystemFont,'SF Pro Display','Inter',system-ui,sans-serif;"
    "height:100%;overflow:hidden;-webkit-font-smoothing:antialiased;}"
    ".mono{font-family:ui-monospace,'SF Mono','JetBrains Mono',Menlo,Consolas,monospace;font-variant-numeric:tabular-nums;}"
    ".ic{display:inline-block;vertical-align:middle;flex-shrink:0;}"
    ;; Native Mobile Shell
    ".app{display:flex;flex-direction:column;height:100dvh;max-width:560px;margin:0 auto;background:var(--ground);position:relative;}"
    ".scroll{flex:1 1 auto;overflow-y:auto;-webkit-overflow-scrolling:touch;padding:0 16px 110px;}"
    "#nowBar{position:sticky;top:0;z-index:9;background:var(--ground);padding:6px 0 8px;}"
    ".now-modes{display:flex;align-items:center;gap:8px;}"
    "#nowBar .seg-pill{flex:1;display:flex;}"
    "#nowBar .icon-btn{width:40px;height:40px;color:var(--accent-ink);background:var(--accent);border:0;}"
    ".rail-body .parked .micro{color:var(--violet);}"
    "#nowBar .seg-opt{flex:1;font-size:13px;height:36px;justify-content:center;padding:0 4px;}"
    "#nowBar .seg-opt.active{color:var(--ink);border:1px solid var(--line-strong);}"
    ".now-search{display:flex;align-items:center;gap:7px;margin-top:7px;}"
    ".now-search label{display:flex;min-width:0;flex:1;align-items:center;gap:7px;color:var(--ink-2);background:var(--surface);border-radius:10px;border:1px solid var(--line);padding:0 9px;}"
    ".now-search label:focus-within{border-color:var(--accent);}"
    "#nowSearch{background:transparent;min-width:0;width:100%;height:37px;font-size:16px;color:var(--ink);outline:none;border:0;}"
    "#nowSearch::placeholder{color:var(--ink-2);font-size:13px;}"
    "#nowFold,#nowAttention,.group-toggle,.session-open,.session-tools{border:0;background:transparent;color:var(--ink-2);cursor:pointer;font:inherit;}"
    "#nowFold,#nowAttention{height:38px;font-size:12px;font-weight:650;padding:0 3px;}"
    "#nowAttention{color:var(--warning);}"
    ".group-toggle{width:100%;display:flex;align-items:center;gap:7px;padding:0 2px;min-height:42px;font-size:14px;font-weight:700;color:var(--ink);}"
    ".group-toggle .group-name{flex:1;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;text-align:left;}"
    ".group-toggle .mono{font-weight:500;font-size:12px;color:var(--ink-2);display:flex;align-items:center;gap:5px;}"
    ".group-toggle .led{width:7px;height:7px;}"
    ".rail-group{margin-bottom:5px;}"
    ".rail-body{border:1px solid var(--line);border-radius:14px;overflow:hidden;background:var(--surface);}"
    ".rail-body>*+*{border-top:1px solid var(--line);}"
    ".rail-body .session-card{display:flex;align-items:center;min-width:0;padding:0 5px 0 0;}"
    ".session-open{display:flex;min-width:0;flex:1;text-align:left;align-items:center;gap:9px;color:var(--ink);padding:10px 5px 10px 11px;min-height:60px;}"
    ".session-open .row-title{display:block;font-size:14px;}"
    ".session-open .session-info{overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-size:12px;color:var(--ink-2);}"
    ".session-tools{width:38px;min-height:44px;padding:0;font-size:18px;}"
    ".session-tools[aria-expanded=true]{color:var(--accent);}"
    ".rail-body .glass-actions{padding:0 10px 10px;}"
    ".session-open:active,.group-toggle:active{background:var(--sunken);}"
    ".group-toggle .led.frozen{background:var(--violet);}"
    "#mainView .rail-body .hero-card{margin:0;border-radius:0;border-width:0;border-left:3px solid var(--warning);}"
    ".rail-body .parked .row-title{color:var(--ink-2);}"
    ".rail-body .session-card .micro{font-size:10px;}"
    ".rail-body .session-card .squircle{width:30px;height:30px;border-radius:9px;font-size:11px;}"
    ;; Calm Large-Title Header (max 3 icon buttons)
    ".hdr{display:flex;align-items:flex-end;justify-content:space-between;padding:calc(14px + env(safe-area-inset-top)) 0 12px;gap:10px;}"
    ".hdr-left{display:flex;flex-direction:column;gap:2px;min-width:0;}"
    ".hdr-kicker{font-size:11px;font-weight:700;letter-spacing:0.08em;color:var(--ink-3);display:flex;align-items:center;gap:6px;}"
    ".hdr-title{font-size:28px;font-weight:800;letter-spacing:-0.03em;line-height:1.1;margin:0;}"
    ".hdr-tools{display:flex;align-items:center;gap:7px;padding-bottom:2px;flex-shrink:0;}"
    ".icon-btn{width:36px;height:36px;border-radius:10px;border:1px solid var(--line-strong);background:var(--surface);"
    "color:var(--ink-2);cursor:pointer;display:inline-flex;align-items:center;justify-content:center;position:relative;transition:transform 0.1s;}"
    ".icon-btn:active{transform:scale(0.93);}"
    ".tool-pill{height:32px;padding:0 11px;border-radius:999px;border:1px solid var(--line-strong);background:var(--surface);"
    "color:var(--ink-2);font-size:11.5px;font-weight:700;letter-spacing:0.02em;cursor:pointer;display:inline-flex;align-items:center;gap:5px;}"
    ".tool-pill:active{transform:scale(0.95);}"
    ;; LED Dot
    ".led{width:7px;height:7px;border-radius:50%;background:var(--success);display:inline-block;flex-shrink:0;}"
    ".led.warn{background:var(--warning);box-shadow:0 0 8px var(--warning);}"
    ".led.info{background:var(--info);box-shadow:0 0 8px var(--info);}"
    ".led.err{background:var(--danger);}"
    ".led.idle{background:var(--ink-3);}"
    "@keyframes pulse{0%,100%{opacity:1}50%{opacity:0.35}}"
    ".led.pulse{animation:pulse 1.4s ease-in-out infinite;}"
    ;; Calm Status Banner
    ".status-bar{display:flex;align-items:center;justify-content:space-between;padding:11px 14px;border-radius:var(--r-group);"
    "background:var(--surface);border:1px solid var(--line);margin-bottom:14px;font-size:13px;font-weight:600;color:var(--ink-2);gap:8px;}"
    ".status-bar.attention{background:var(--warning-soft);border-color:var(--warning);color:var(--ink);}"
    ;; Horizontal Filter Pill Rail
    ".rail{display:flex;gap:7px;overflow-x:auto;padding:2px 0 14px;scrollbar-width:none;}"
    ".rail::-webkit-scrollbar{display:none;}"
    ".chip{flex:0 0 auto;height:32px;padding:0 12px;border-radius:999px;border:1px solid var(--line);background:var(--surface);"
    "color:var(--ink-2);font-size:12px;font-weight:600;display:inline-flex;align-items:center;gap:5px;cursor:pointer;}"
    ".chip.active{background:var(--ink);color:var(--ground);border-color:transparent;}"
    ;; Section Headers & Flush Grouped Lists with Swipe-Left Actions
    ".sec-lbl{font-size:11px;font-weight:700;letter-spacing:0.08em;text-transform:uppercase;color:var(--ink-3);padding:8px 4px 7px;display:flex;justify-content:space-between;align-items:center;}"
    ".group{background:var(--surface);border-radius:var(--r-group);border:1px solid var(--line);overflow:hidden;margin-bottom:18px;}"
    ".swipe-wrap{position:relative;overflow:hidden;background:var(--raised);}"
    ".swipe-wrap + .swipe-wrap::before{content:'';position:absolute;top:0;left:64px;right:0;height:1px;background:var(--line);z-index:2;}"
    ".swipe-actions{position:absolute;top:0;right:0;bottom:0;display:flex;align-items:stretch;}"
    ".swipe-act{border:none;padding:0 16px;font-size:12px;font-weight:700;cursor:pointer;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:3px;min-width:68px;}"
    ".swipe-act.park{background:var(--warning-soft);color:var(--warning);}"
    ".swipe-act.arch{background:var(--success-soft);color:var(--success);}"
    ".swipe-act.rest{background:var(--accent-soft);color:var(--accent);}"
    ".row{display:flex;align-items:center;gap:12px;padding:12px 14px;cursor:pointer;position:relative;background:var(--surface);transition:transform 0.2s cubic-bezier(0.22,1,0.36,1),background 0.12s;will-change:transform;}"
    ".row:active{background:var(--raised);}"
    ".row + .row::before{content:'';position:absolute;top:0;left:64px;right:0;height:1px;background:var(--line);}"
    ".row-body{flex:1;min-width:0;display:flex;flex-direction:column;gap:3px;}"
    ".row-top{display:flex;align-items:center;justify-content:space-between;gap:8px;}"
    ".row-title{font-size:15px;font-weight:650;letter-spacing:-0.01em;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;}"
    ".row-time{font-size:11.5px;color:var(--ink-3);flex-shrink:0;}"
    ".row-sub{font-size:13px;color:var(--ink-2);white-space:nowrap;overflow:hidden;text-overflow:ellipsis;}"
    ".row-meta{display:flex;align-items:center;gap:6px;font-size:11.5px;color:var(--ink-3);}"
    ;; Harness Squircle & Sender Avatars
    ".squircle{width:38px;height:38px;border-radius:11px;display:grid;place-items:center;font-size:12px;font-weight:800;letter-spacing:0.03em;flex-shrink:0;position:relative;}"
    ".squircle.claude{background:var(--accent-soft);color:var(--accent);}"
    ".squircle.agy{background:var(--success-soft);color:var(--success);}"
    ".squircle.codex{background:rgba(79,163,227,0.16);color:var(--info);}"
    ".squircle.gemini{background:rgba(167,139,250,0.16);color:var(--violet);}"
    ".squircle.opencode{background:rgba(167,139,250,0.16);color:var(--violet);}"
    ".squircle.shell{background:var(--raised);color:var(--ink-2);}"
    ".squircle .badge-dot{position:absolute;bottom:-2px;right:-2px;width:10px;height:10px;border-radius:50%;border:2px solid var(--surface);}"
    ".avatar{width:36px;height:36px;border-radius:50%;background:var(--raised);color:var(--ink-2);display:grid;place-items:center;font-size:12px;font-weight:800;flex-shrink:0;}"
    ".avatar.task{background:var(--accent-soft);color:var(--accent);}"
    ;; Micro Tags
    ".micro{font-size:10px;font-weight:800;letter-spacing:0.05em;text-transform:uppercase;padding:2px 6px;border-radius:5px;display:inline-flex;align-items:center;gap:3px;flex-shrink:0;}"
    ".micro.yolo{background:var(--accent-soft);color:var(--accent);}"
    ".micro.blocked{background:var(--warning-soft);color:var(--warning);}"
    ".micro.working{background:rgba(79,163,227,0.16);color:var(--info);}"
    ".micro.done,.micro.ready{background:var(--success-soft);color:var(--success);}"
    ".micro.stuck,.micro.error{background:var(--danger-soft);color:var(--danger);}"
    ".micro.proc{background:var(--raised);color:var(--ink-2);border:1px solid var(--line-strong);}"
    ".cnt-pill{font-size:11px;font-weight:700;color:var(--ink-2);background:var(--raised);padding:1px 7px;border-radius:999px;flex-shrink:0;}"
    ".chev{color:var(--ink-3);display:inline-flex;align-items:center;flex-shrink:0;}"
    ;; Needs-You Hero Card
    ".hero-card{background:linear-gradient(155deg,var(--glass-hi),var(--glass-lo));backdrop-filter:blur(18px) saturate(145%);-webkit-backdrop-filter:blur(18px) saturate(145%);border:1px solid var(--warning);border-radius:var(--r-group);padding:14px;margin-bottom:12px;display:flex;flex-direction:column;gap:10px;cursor:pointer;box-shadow:var(--glass-shadow),inset 0 1px 0 var(--glass-sheen);}"
    ".hero-quote{background:var(--sunken);border-radius:9px;padding:10px 11px;font-size:12px;line-height:1.42;color:var(--ink);white-space:pre-wrap;word-break:break-word;max-height:96px;overflow:hidden;}"
    ;; Frosted-Glass Session & Thread Cards (Tailnet Bi-Directional Sync)
    "[data-system='cassette-braun']{--glass-hi:rgba(36,35,30,0.78);--glass-lo:rgba(20,20,17,0.68);--glass-border:rgba(255,252,240,0.12);--glass-sheen:rgba(255,252,240,0.10);--glass-shadow:0 8px 24px rgba(0,0,0,0.30);--glass-act-bg:rgba(255,252,240,0.06);}"
    "[data-system='y2k-silver']{--glass-hi:rgba(255,255,255,0.82);--glass-lo:rgba(241,245,252,0.68);--glass-border:rgba(15,23,42,0.10);--glass-sheen:rgba(255,255,255,0.85);--glass-shadow:0 8px 24px rgba(15,23,42,0.08);--glass-act-bg:rgba(15,23,42,0.05);}"
    "[data-system='frutiger-aero']{--glass-hi:rgba(22,58,78,0.72);--glass-lo:rgba(10,32,45,0.62);--glass-border:rgba(186,230,253,0.22);--glass-sheen:rgba(255,255,255,0.18);--glass-shadow:0 10px 28px rgba(2,14,22,0.38);--glass-act-bg:rgba(186,230,253,0.10);}"
    ".glass-stack{display:flex;flex-direction:column;gap:10px;margin-bottom:18px;}"
    ".glass-card{position:relative;display:flex;flex-direction:column;gap:9px;padding:13px 14px;border-radius:var(--r-group);"
    "background:linear-gradient(155deg,var(--glass-hi),var(--glass-lo));"
    "backdrop-filter:blur(18px) saturate(145%);-webkit-backdrop-filter:blur(18px) saturate(145%);"
    "border:1px solid var(--glass-border);box-shadow:var(--glass-shadow),inset 0 1px 0 var(--glass-sheen);"
    "cursor:pointer;transition:transform 0.14s ease,border-color 0.16s ease,box-shadow 0.16s ease;}"
    ".glass-card:active{transform:scale(0.985);}"
    ".glass-card.is-blocked{border-color:var(--warning);box-shadow:0 8px 26px rgba(235,162,40,0.14),inset 0 1px 0 var(--glass-sheen);}"
    ".glass-card.is-working{border-color:rgba(79,163,227,0.32);}"
    ".glass-card.is-unread{border-color:rgba(79,163,227,0.38);}"
    ".glass-card.is-frozen{border-color:rgba(167,139,250,0.36);}"
    ".glass-top{display:flex;align-items:center;justify-content:space-between;gap:10px;min-width:0;}"
    ".glass-head{display:flex;align-items:center;gap:10px;min-width:0;flex:1;}"
    ".glass-title-wrap{min-width:0;flex:1;display:flex;flex-direction:column;gap:2px;}"
    ".glass-badges{display:flex;align-items:center;gap:5px;flex-shrink:0;flex-wrap:wrap;justify-content:flex-end;}"
    ".glass-body{font-size:12.5px;line-height:1.42;color:var(--ink-2);display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical;overflow:hidden;}"
    ".glass-actions{display:flex;align-items:center;gap:6px;flex-wrap:wrap;padding-top:2px;}"
    ".glass-act{height:28px;padding:0 10px;border-radius:999px;border:1px solid var(--glass-border);background:var(--glass-act-bg);"
    "backdrop-filter:blur(10px);-webkit-backdrop-filter:blur(10px);color:var(--ink);font-size:11.5px;font-weight:700;"
    "display:inline-flex;align-items:center;gap:4px;cursor:pointer;transition:transform 0.1s ease,background 0.12s ease;}"
    ".glass-act:active{transform:scale(0.95);}"
    ".glass-act.accent{background:var(--accent-soft);color:var(--accent);border-color:rgba(235,94,40,0.30);}"
    ".glass-act.approve{background:var(--success-soft);color:var(--success);border-color:rgba(44,197,125,0.30);}"
    ".glass-act.reject,.glass-act.danger{background:var(--danger-soft);color:var(--danger);border-color:rgba(230,72,72,0.30);}"
    ".glass-reply-row{display:flex;gap:6px;align-items:center;margin-top:2px;}"
    ".glass-reply-in{flex:1;height:32px;border-radius:999px;border:1px solid var(--glass-border);background:var(--sunken);color:var(--ink);padding:0 12px;font-size:12px;outline:none;}"
    ".glass-reply-in:focus{border-color:var(--accent);}"
    ".unread-dot{width:7px;height:7px;border-radius:50%;background:var(--info);box-shadow:0 0 8px var(--info);display:inline-block;flex-shrink:0;}"
    ".micro.unread{background:rgba(79,163,227,0.16);color:var(--info);}"
    ".micro.frozen{background:rgba(167,139,250,0.16);color:var(--violet);}"
    ".sync-pill{display:inline-flex;align-items:center;gap:5px;padding:2px 8px;border-radius:999px;border:1px solid var(--glass-border);background:var(--glass-act-bg);font-size:10px;font-weight:700;letter-spacing:0.05em;color:var(--ink-2);}"
    ".sync-pill.live{color:var(--success);border-color:rgba(44,197,125,0.28);}"
    ;; Tactile Buttons
    ".btn{display:inline-flex;align-items:center;justify-content:center;gap:6px;height:40px;padding:0 14px;border-radius:var(--r-ctrl);"
    "border:1px solid var(--line-strong);background:var(--raised);color:var(--ink);font-size:13px;font-weight:700;cursor:pointer;flex:0 0 auto;}"
    ".btn:active{transform:scale(0.97);}"
    ".btn.sm{height:34px;padding:0 11px;font-size:12px;}"
    ".btn.lg{height:48px;width:100%;font-size:15px;border-radius:12px;}"
    ".btn.accent{background:var(--accent);color:var(--accent-ink);border-color:transparent;}"
    ".btn.approve{background:var(--success);color:var(--success-ink);border-color:transparent;}"
    ".btn.reject{background:transparent;color:var(--danger);border-color:var(--danger);}"
    ".btn.selected{background:var(--accent);color:var(--accent-ink);border-color:transparent;}"
    ".grid2{display:grid;grid-template-columns:1fr 1fr;gap:8px;}"
    ".seg{display:grid;grid-template-columns:repeat(3,1fr);gap:6px;}"
    ".seg-pill{display:inline-flex;background:var(--sunken);border:1px solid var(--line-strong);border-radius:9px;padding:2px;gap:2px;}"
    ".seg-opt{border:none;background:transparent;color:var(--ink-2);font-size:11.5px;font-weight:700;height:28px;padding:0 10px;border-radius:7px;cursor:pointer;display:inline-flex;align-items:center;gap:5px;}"
    ".seg-opt.active{background:var(--raised);color:var(--ink);box-shadow:0 1px 3px rgba(0,0,0,0.25);}"
    ;; Floating Thumb FAB
    ".fab{position:fixed;right:max(18px,calc(50% - 262px));bottom:calc(74px + env(safe-area-inset-bottom));"
    "width:52px;height:52px;border-radius:50%;border:none;background:var(--accent);color:var(--accent-ink);"
    "display:grid;place-items:center;cursor:pointer;z-index:25;"
    "box-shadow:0 6px 20px rgba(0,0,0,0.42);transition:transform 0.14s;}"
    ".fab:active{transform:scale(0.92);}"
    ;; Frosted Native Tab Bar with Live Badges
    ".tabbar{position:fixed;bottom:0;left:0;right:0;max-width:560px;margin:0 auto;display:grid;grid-template-columns:repeat(4,1fr);"
    "background:var(--frosted);backdrop-filter:blur(20px);-webkit-backdrop-filter:blur(20px);"
    "border-top:1px solid var(--line);padding:6px 12px calc(8px + env(safe-area-inset-bottom));z-index:20;}"
    ".tab-btn{border:none;background:transparent;color:var(--ink-3);padding:4px 0;font-size:10.5px;font-weight:700;"
    "display:flex;flex-direction:column;align-items:center;gap:3px;cursor:pointer;position:relative;}"
    ".tab-btn .ico-wrap{position:relative;display:inline-flex;align-items:center;justify-content:center;height:22px;}"
    ".tab-btn.active{color:var(--accent);}"
    ".nav-badge{position:absolute;top:-4px;right:-12px;min-width:16px;height:16px;padding:0 4px;border-radius:999px;"
    "background:var(--accent);color:var(--accent-ink);font-size:10px;font-weight:800;display:none;align-items:center;justify-content:center;}"
    ".nav-badge.show{display:inline-flex;}"
    ".nav-badge.warn{background:var(--warning);color:var(--warning-ink);}"
    ;; Spring-Animated Native Sheets
    ".backdrop{position:fixed;inset:0;background:rgba(0,0,0,0.56);backdrop-filter:blur(4px);z-index:40;"
    "display:flex;align-items:flex-end;justify-content:center;opacity:0;pointer-events:none;transition:opacity 0.18s ease;}"
    ".backdrop.open{opacity:1;pointer-events:auto;}"
    ".sheet{width:100%;max-width:560px;max-height:92dvh;background:var(--surface);border-radius:20px 20px 0 0;"
    "display:flex;flex-direction:column;overflow:hidden;transform:translateY(100%);transition:transform 0.24s cubic-bezier(0.22,1,0.36,1);"
    "box-shadow:0 -10px 36px rgba(0,0,0,0.5);}"
    ".backdrop.open .sheet{transform:translateY(0);}"
    ".sheet.full{height:100dvh;max-height:100dvh;border-radius:0;}"
    ".grabber-hit{padding:10px 0 4px;cursor:grab;display:flex;justify-content:center;flex-shrink:0;touch-action:none;}"
    ".grabber{width:38px;height:4px;border-radius:99px;background:var(--line-strong);}"
    ".sheet-hdr{flex:0 0 auto;display:flex;align-items:center;justify-content:space-between;gap:8px;padding:10px 14px;border-bottom:1px solid var(--line);}"
    ".sheet.full .sheet-hdr{padding-top:calc(10px + env(safe-area-inset-top));}"
    "#vtBackdrop .sheet-hdr{flex-wrap:wrap;gap:6px;padding:calc(6px + env(safe-area-inset-top)) 12px 6px;}"
    "#vtBackdrop .pane-heading{display:flex;flex-direction:column;min-width:0;flex:1;gap:3px;}"
    "#vtMeta{font-size:12px;color:var(--ink-2);white-space:nowrap;overflow:hidden;text-overflow:ellipsis;}"
    "#vtMeta.stale{color:var(--warning);}"
    "#vtBackdrop .pane-tools{display:flex;align-items:center;gap:5px;}"
    "#vtBackdrop .pane-tools .btn{min-width:38px;height:40px;padding:0 8px;}"
    "#vtBackdrop .seg-opt{height:34px;font-size:13px;flex:1;justify-content:center;}"
    "#paneModeSeg{margin:6px 12px;flex-shrink:0;}"
    "#vtBackdrop .pane-sw-pill{min-height:34px;font-size:12px;}"
    "#vtBackdrop .pane-switcher{flex-shrink:0;}"
    "#vtBackdrop .af-user{margin-left:auto;width:fit-content;}"
    "#vtBackdrop .agent-feed>div{flex-shrink:0;min-width:0;}"
    "#vtBackdrop .af-activity span{overflow-wrap:anywhere;min-width:0;}"
    "#vtBackdrop .af-activity button,#vtBackdrop .chip,#vtBackdrop .keybar .btn,.glass-actions .glass-act{min-height:36px;}"
    "#vtBackdrop .composer{font-size:16px;min-width:0;}"
    "#vtBackdrop .sheet-foot button{flex-shrink:0;}"
    "#vtBackdrop .sheet-foot button:disabled{opacity:.5;}"
    "#vtBackdrop .af-approval .hero-quote{overflow:auto;}"
    "#vtBackdrop .af-approval button{min-height:42px;height:auto;padding:6px;}"
    "#vtBackdrop .af-approval{max-height:32dvh;overflow:auto;}"
    "@media(max-height:520px){#vtPromptBar,#agentChipsBar{display:none!important;}#vtBackdrop .sheet-foot{padding-block:5px;}}"
    "@media(prefers-reduced-motion:reduce){*,*::before,*::after{animation:none!important;transition:none!important;scroll-behavior:auto!important;}}"
    ".sheet-body{flex:1 1 auto;overflow-y:auto;-webkit-overflow-scrolling:touch;padding:16px;display:flex;flex-direction:column;gap:14px;}"
    ".sheet-foot{flex:0 0 auto;padding:10px 14px calc(12px + env(safe-area-inset-bottom));border-top:1px solid var(--line);background:var(--surface);}"
    ;; Fields & Switch
    ".field{flex:1 1 auto;width:100%;height:42px;background:var(--sunken);color:var(--ink);border:1px solid var(--line-strong);"
    "border-radius:var(--r-ctrl);padding:0 12px;font-size:14px;outline:none;font-family:inherit;}"
    ".field:focus{border-color:var(--accent);}"
    "textarea.composer{flex:1 1 auto;width:100%;min-height:40px;max-height:112px;background:var(--sunken);color:var(--ink);"
    "border:1px solid var(--line-strong);border-radius:12px;padding:9px 12px;font-size:14px;line-height:1.38;outline:none;resize:none;font-family:inherit;}"
    "textarea.composer:focus{border-color:var(--accent);}"
    ".lbl{font-size:11px;font-weight:700;letter-spacing:0.06em;text-transform:uppercase;color:var(--ink-3);margin-bottom:6px;display:block;}"
    ".switch-row{display:flex;align-items:center;justify-content:space-between;gap:12px;padding:12px 14px;background:var(--raised);border-radius:12px;cursor:pointer;}"
    ".sw{position:relative;width:46px;height:26px;border-radius:99px;background:var(--sunken);border:1px solid var(--line-strong);flex-shrink:0;transition:background 0.16s;}"
    ".sw.on{background:var(--accent);border-color:transparent;}"
    ".sw::after{content:'';position:absolute;top:2px;left:2px;width:20px;height:20px;border-radius:50%;background:var(--ink);transition:transform 0.16s;}"
    ".sw.on::after{transform:translateX(20px);background:var(--accent-ink);}"
    ;; Thread Bubbles in Reader Sheet
    ".msg-entry{padding:12px 14px;border-radius:12px;background:var(--raised);display:flex;flex-direction:column;gap:6px;}"
    ".msg-entry-hdr{display:flex;justify-content:space-between;font-size:12px;font-weight:700;color:var(--ink-2);}"
    ".msg-entry-body{font-size:14px;line-height:1.55;color:var(--ink);white-space:pre-wrap;word-break:break-word;}"
    ;; Structured Agent Feed
    ".agent-feed{flex:1 1 auto;min-height:0;overflow-y:auto;-webkit-overflow-scrolling:touch;padding:14px 14px 18px;display:flex;flex-direction:column;gap:16px;background:var(--ground);}"
    ".af-user.optimistic{opacity:.62;}"
    ".af-thought{display:inline-flex;align-items:center;gap:6px;padding:5px 10px;border-radius:999px;background:var(--sunken);border:1px solid var(--line);color:var(--ink-3);font-size:11.5px;max-width:100%;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;align-self:flex-start;cursor:pointer;}"
    ".af-tbl-wrap{overflow-x:auto;border:1px solid var(--line);border-radius:8px;}"
    ".af-tbl{width:100%;border-collapse:collapse;font-size:.875em;font-variant-numeric:tabular-nums;}"
    ".af-tbl th,.af-tbl td{padding:7px 10px;border-bottom:1px solid var(--line);text-align:start;white-space:nowrap;}"
    ".af-tbl th{background:var(--sunken);font-weight:700;color:var(--ink-2);}"
    ".af-quote{padding:.25em .9em;border-inline-start:3px solid var(--accent);color:var(--ink-2);}"
    ".af-hr{border:none;border-top:1px solid var(--line);}"
    ".af-asst a{color:var(--accent);text-decoration:underline;text-underline-offset:.18em;}"
    ".feed-jump{position:absolute;right:14px;bottom:14px;z-index:12;display:none;align-items:center;gap:5px;padding:7px 12px;border-radius:999px;background:var(--accent);color:#fff;font-size:12px;font-weight:700;border:none;box-shadow:0 4px 14px rgba(0,0,0,.35);cursor:pointer;}"
    ".pane-switcher{display:flex;gap:6px;overflow-x:auto;padding:6px 14px;background:var(--sunken);border-bottom:1px solid var(--line);scrollbar-width:none;}"
    ".pane-switcher::-webkit-scrollbar{display:none;}"
    ".pane-sw-pill{display:inline-flex;align-items:center;gap:6px;padding:4px 10px;border-radius:999px;border:1px solid var(--line);background:var(--surface);color:var(--ink-2);font-size:11.5px;font-weight:600;white-space:nowrap;cursor:pointer;flex-shrink:0;}"
    ".pane-sw-pill.active{border-color:var(--accent);background:var(--accent-soft,rgba(124,92,255,.16));color:var(--ink);}"
    ".prompt-jump-pop{position:absolute;top:48px;right:12px;left:12px;max-height:240px;overflow-y:auto;z-index:20;display:none;flex-direction:column;gap:4px;padding:8px;border-radius:12px;background:var(--surface);border:1px solid var(--line);box-shadow:0 10px 28px rgba(0,0,0,.45);}"
    ".prompt-jump-item{padding:7px 10px;border-radius:8px;background:var(--sunken);color:var(--ink);font-size:12px;text-align:left;border:none;cursor:pointer;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;}"
    ".conn-banner{display:none;align-items:center;justify-content:center;gap:7px;padding:6px 12px;background:rgba(245,158,11,.16);color:#f59e0b;border-bottom:1px solid rgba(245,158,11,.35);font-size:12px;font-weight:600;}"
    ".micro.frozen{background:rgba(56,189,248,.16);color:#38bdf8;}"
    ;; Enchant Edit reading measure and type hierarchy, using the active Loom palette.
    ".af-user,.af-asst{font-family:var(--f-body,system-ui,sans-serif);font-size:1rem;overflow-wrap:anywhere;color:var(--ink);}"
    ".af-user{max-width:90%;background:var(--accent-soft);padding:9px 14px;border-radius:16px 16px 4px 16px;line-height:1.5;white-space:pre-wrap;}"
    ".af-asst{max-width:68ch;margin-inline:auto;line-height:1.65;}"
    ".af-asst>*{margin:0;}.af-asst>*+*{margin-block-start:.85em;}"
    ".af-asst :is(h2,h3,h4){font-family:var(--f-display,inherit);line-height:1.25;letter-spacing:-.022em;text-wrap:balance;font-weight:700;}"
    ".af-asst h2{font-size:1.4em;}.af-asst h3{font-size:1.2em;}.af-asst h4{font-size:1.05em;}"
    ".af-asst>*+:is(h2,h3,h4){margin-block-start:1.35em;}.af-asst>:is(h2,h3,h4)+*{margin-block-start:.45em;}"
    ".af-asst :is(ul,ol){padding-inline-start:1.5em;}.af-asst li+li{margin-top:.38em;}"
    ".af-asst li::marker{color:var(--ink-2);font-weight:600;}"
    ".af-asst code{font-family:ui-monospace,'SF Mono',Menlo,monospace;font-size:.88em;background:var(--raised);padding:.1em .32em;border-radius:4px;}"
    ".af-code-wrap{border-radius:10px;border:1px solid var(--line-strong);background:var(--sunken);overflow:hidden;}"
    ".af-code-hdr{display:flex;align-items:center;justify-content:space-between;padding:5px 10px;border-bottom:1px solid var(--line);font-size:11px;color:var(--ink-3);}"
    ".af-code-pre{margin:0;padding:12px;overflow-x:auto;font-size:.875em;line-height:1.55;white-space:pre;color:var(--ink);}"
    ".af-tool{background:var(--surface);border:1px solid var(--line);border-radius:11px;overflow:hidden;}"
    ".af-tool-hdr{display:flex;align-items:center;gap:8px;padding:9px 12px;cursor:pointer;font-size:12.5px;user-select:none;}"
    ".af-tool-hdr:active{background:var(--raised);}"
    ".af-tool-name{font-weight:700;color:var(--ink);flex-shrink:0;}"
    ".af-tool-tgt{flex:1;min-width:0;color:var(--ink-2);white-space:nowrap;overflow:hidden;text-overflow:ellipsis;font-size:12px;}"
    ".af-tool-body{border-top:1px solid var(--line);background:var(--sunken);padding:10px 12px;font-size:11.5px;line-height:1.45;white-space:pre-wrap;word-break:break-word;max-height:220px;overflow:auto;color:var(--ink-2);}"
    ".af-diff{border:1px solid var(--line-strong);border-radius:11px;overflow:hidden;background:var(--sunken);}"
    ".af-diff-hdr{display:flex;align-items:center;justify-content:space-between;padding:7px 11px;background:var(--surface);border-bottom:1px solid var(--line);font-size:12px;gap:8px;}"
    ".af-diff-body{overflow-x:auto;padding:6px 0;font-size:11.5px;line-height:1.45;}"
    ".af-diff-ln{padding:0 10px;white-space:pre;}"
    ".af-diff-ln.add{background:var(--success-soft);color:var(--success);}"
    ".af-diff-ln.del{background:var(--danger-soft);color:var(--danger);}"
    ".af-activity{display:flex;align-items:center;justify-content:space-between;gap:10px;padding:9px 12px;border-radius:11px;background:var(--surface);border:1px solid var(--line-strong);font-size:12.5px;color:var(--ink-2);}"
    ".af-approval{flex:0 0 auto;margin:0 12px 8px;padding:12px;border-radius:12px;background:var(--surface);border:1px solid var(--warning);display:flex;flex-direction:column;gap:8px;box-shadow:0 -4px 16px rgba(0,0,0,0.28);}"
    ".af-chips{flex:0 0 auto;display:flex;gap:6px;padding:7px 12px;overflow-x:auto;border-top:1px solid var(--line);background:var(--surface);scrollbar-width:none;}"
    ".af-chips::-webkit-scrollbar{display:none;}"
    ".sel-banner{position:sticky;top:6px;z-index:5;align-self:center;background:var(--ink);color:var(--ground);font-size:11px;font-weight:700;padding:4px 10px;border-radius:999px;display:none;}"
    ;; VT Stage & Keybar
    ".vt-stage{flex:1 1 auto;min-height:0;overflow:auto;padding:10px;font-size:var(--vt-fs,11.5px);line-height:1.38;background:#0a0b0d;color:#f0eee6;"
    "-webkit-overflow-scrolling:touch;position:relative;"
    "--vt-palette-0:#18181b;--vt-palette-1:#f87171;--vt-palette-2:#4ade80;--vt-palette-3:#facc15;"
    "--vt-palette-4:#60a5fa;--vt-palette-5:#c084fc;--vt-palette-6:#22d3ee;--vt-palette-7:#e4e4e7;"
    "--vt-palette-8:#71717a;--vt-palette-9:#fca5a5;--vt-palette-10:#86efac;--vt-palette-11:#fde047;"
    "--vt-palette-12:#93c5fd;--vt-palette-13:#d8b4fe;--vt-palette-14:#67e8f9;--vt-palette-15:#fafafa;}"
    ".vt-stage.fit{overflow-x:hidden;overflow-y:auto;}"
    ".vt-stage.fit>div,.vt-stage.fit pre{margin:0;font-family:inherit;white-space:pre-wrap!important;word-break:break-word;max-width:100%;}"
    ".vt-stage.full{overflow:auto;}"
    ".vt-stage.full>div,.vt-stage.full pre{margin:0;font-family:inherit;white-space:pre!important;}"
    ".keybar{flex:0 0 auto;display:flex;gap:6px;padding:7px 12px;background:var(--surface);border-top:1px solid var(--line);overflow-x:auto;scrollbar-width:none;}"
    ".keybar::-webkit-scrollbar{display:none;}"
    ;; Toast with Undo
    ".toast{position:fixed;top:calc(14px + env(safe-area-inset-top));left:50%;transform:translateX(-50%) translateY(-8px);"
    "background:var(--ink);color:var(--ground);padding:8px 14px;border-radius:999px;font-size:12.5px;font-weight:700;"
    "z-index:99;opacity:0;pointer-events:none;transition:opacity 0.18s,transform 0.18s;box-shadow:0 6px 20px rgba(0,0,0,0.4);"
    "display:inline-flex;align-items:center;gap:10px;max-width:92vw;}"
    ".toast.show{opacity:1;pointer-events:auto;transform:translateX(-50%) translateY(0);}"
    ".toast-undo{border:none;background:var(--accent);color:var(--accent-ink);padding:3px 9px;border-radius:999px;font-size:11.5px;font-weight:800;cursor:pointer;}"
    ".empty{text-align:center;color:var(--ink-2);padding:44px 20px;display:flex;flex-direction:column;align-items:center;gap:12px;font-size:14px;}"
    ;; CARI Perceptual Themes
    "[data-system='cassette-braun'] body,[data-system='cassette-braun'] .app{background-color:#10100e;background-image:radial-gradient(rgba(255,252,240,0.05) 1px,transparent 1px);background-size:12px 12px;}"
    "[data-system='cassette-braun'] .hdr-title{font-family:ui-monospace,'SF Mono',Menlo,monospace;text-transform:uppercase;letter-spacing:0.06em;font-size:24px;}"
    "[data-system='cassette-braun'] .group,[data-system='cassette-braun'] .status-bar,[data-system='cassette-braun'] .hero-card{border-radius:6px;border:1px solid #35342d;background:#171714;}"
    "[data-system='cassette-braun'] .squircle,[data-system='cassette-braun'] .avatar{border-radius:5px;border:1px solid #3a3830;}"
    "[data-system='cassette-braun'] .btn,[data-system='cassette-braun'] .icon-btn,[data-system='cassette-braun'] .tool-pill{border-radius:5px;}"
    "[data-system='y2k-silver'] body,[data-system='y2k-silver'] .app{background:linear-gradient(180deg,#eef3fa 0%,#cfd8e6 100%);}"
    "[data-system='y2k-silver'] .hdr-title{font-style:italic;font-weight:900;letter-spacing:-0.04em;color:#0b1736;}"
    "[data-system='y2k-silver'] .group,[data-system='y2k-silver'] .hero-card{background:linear-gradient(180deg,#ffffff 0%,#edf2f8 100%);border:1px solid #adb9cc;border-radius:16px;box-shadow:inset 0 1px 0 #ffffff,0 3px 10px rgba(15,23,42,0.08);}"
    "[data-system='frutiger-aero'] body,[data-system='frutiger-aero'] .app{background-color:#061b26;background-image:radial-gradient(circle at 14% 8%,rgba(56,189,248,0.36) 0%,transparent 46%),radial-gradient(circle at 88% 22%,rgba(52,211,153,0.28) 0%,transparent 44%),linear-gradient(180deg,#082838 0%,#051621 100%);}"
    "[data-system='frutiger-aero'] .group,[data-system='frutiger-aero'] .status-bar,[data-system='frutiger-aero'] .hero-card{background:linear-gradient(180deg,rgba(255,255,255,0.14) 0%,rgba(255,255,255,0.06) 100%);backdrop-filter:blur(22px);-webkit-backdrop-filter:blur(22px);border:1px solid rgba(255,255,255,0.22);border-radius:20px;}"
    "[data-system='frutiger-aero'] .sheet{background:linear-gradient(180deg,rgba(14,48,66,0.96) 0%,rgba(6,24,35,0.98) 100%);border-top:1px solid rgba(255,255,255,0.28);}"
    "[data-system='frutiger-aero'] .tabbar{background:rgba(8,32,46,0.78);border-top:1px solid rgba(255,255,255,0.20);}"
    "
    /* Shared mobile layout. The Garden palette follows the phone appearance. */
    [data-system='garden']{
      color-scheme:light dark;--f-display:Georgia,'Iowan Old Style','Noto Serif',serif;
      --glass-hi:var(--surface);--glass-lo:var(--surface);--glass-border:var(--line);
      --glass-shadow:0 2px 6px rgba(29,58,44,.035);--glass-sheen:transparent;--glass-act-bg:var(--raised);
    }
    button,input,textarea,select{font-family:inherit}
    button:focus-visible{outline:2px solid var(--accent);outline-offset:-3px}
    .btn[hidden]{display:none}
    .hdr{padding-block:calc(20px + env(safe-area-inset-top)) 14px;align-items:center}
    .hdr-left{gap:6px}
    .hdr-kicker{font:650 11px system-ui;color:var(--ink-2);letter-spacing:.1em}
    #sessKicker{overflow:hidden;white-space:nowrap;text-overflow:ellipsis}
    .hdr-title{font:600 clamp(30px,9vw,40px)/1.1 var(--f-display,system-ui);letter-spacing:-.045em}
    .hdr-tools{gap:4px}
    .hdr-tools button{border:0;background:transparent;color:var(--ink);width:40px;height:44px}
    .hdr-tools svg{width:20px;height:20px}
    .hdr-tools button:last-child{background:var(--raised);border-radius:50%;height:40px}
    .scroll{padding-bottom:calc(96px + env(safe-area-inset-bottom))}
    #nowBar{padding-top:4px}
    .now-search{margin-top:10px}
    .now-search label{border-radius:14px;padding-inline:12px}
    #nowFold,#nowAttention{height:44px;font-size:13px}
    #nowSearch{height:42px}
    #nowBar .icon-btn{border-radius:14px;width:44px;height:44px}
    .seg-pill{border:none;border-radius:15px;padding:4px}
    #nowBar .seg-opt{border-radius:11px;font-size:14px;font-weight:550}
    #nowBar .seg-opt.active{background:var(--surface);box-shadow:0 1px 4px #102c201a;border:0;color:var(--accent);font-weight:700}
    .group-toggle{font-size:16px;letter-spacing:-.02em;min-height:48px}
    .group-toggle .mono{font:500 12px system-ui}
    .group-toggle .led{box-shadow:none}
    .rail-body{border-radius:var(--r-group);box-shadow:var(--glass-shadow)}
    .session-open{min-height:76px;gap:12px;padding:14px 0 14px 14px}
    .session-open .row-title{font-size:16px}
    .session-open .session-info{font-size:13px;line-height:1.45}
    .session-open .glass-title-wrap{gap:4px}
    .rail-body .session-card .squircle,.hero-card .squircle{width:38px;height:38px;border-radius:50%;font-size:12px}
    .session-open .badge-dot,.hero-card .badge-dot{display:none}
    .rail-body .session-card .micro,.hero-card .micro.blocked{font-size:11px;letter-spacing:0;text-transform:capitalize;font-weight:600;padding:4px 8px;border-radius:9px}
    .session-tools{font-size:15px;width:40px}
    #mainView .rail-body .hero-card{background:var(--surface);border:0;box-shadow:none;padding:16px;gap:13px}
    .hero-card .hero-quote{font:14px/1.5 system-ui;background:var(--warning-soft);border-radius:12px}
    .hero-card .row-meta,.glass-card .row-meta{font:13px system-ui;color:var(--ink-2)}
    .hero-card .row-title,.glass-card .row-title{font-size:16px}
    .hero-card .btn{min-height:44px}

    .brief{padding:16px 3px 30px;color:var(--ink);overflow-wrap:anywhere}
    .brief h2{font-size:25px;line-height:1.15;letter-spacing:-.7px;margin:9px 0}
    .brief p{margin:9px 0 17px;line-height:1.5;color:var(--ink-2);font-size:14px}
    .brief small{font-size:12px;color:var(--ink-2);font-variant-numeric:tabular-nums}
    .brief button{min-height:46px;background:var(--raised);border:1px solid var(--line);border-radius:15px;color:var(--ink);padding:12px;font:inherit;text-align:left}
    .brief button:active{background:var(--accent-soft)}
    .brief .filters{display:flex;gap:6px;margin:16px 0}
    .brief .filters button{font-size:13px;border-radius:22px;flex:1;padding:10px 4px;text-align:center}
    .brief button[aria-pressed=true]{background:var(--ink);color:var(--ground)}
    .brief .outcome{display:block;width:100%;padding:17px;margin-bottom:12px;background:var(--surface)}
    .brief .outcome strong{display:block;font-size:18px;line-height:1.28;margin:10px 0 16px;letter-spacing:-.3px}
    .brief .caption{display:flex;align-items:center;justify-content:space-between;gap:7px;flex-wrap:wrap;font-size:13px}
    .brief .status{color:var(--accent);font-weight:650}
    .brief .steps{display:flex;gap:4px;margin:10px 0}
    .brief .steps i{height:5px;background:var(--line-strong);border-radius:5px;flex:1}
    .brief i.done{background:var(--success)}.brief i.running{background:var(--accent)}
    .brief i.failed,.brief i.uncertain{background:var(--danger)}
    .brief .step{padding:15px 0;border-bottom:1px solid var(--line)}
    .brief .choice{background:var(--accent-soft);border-radius:16px;padding:16px;margin:15px 0}
    .brief .choice p{margin-bottom:0}.brief .choice button{margin-top:12px}.brief .choice>b{display:block}
    .tabbar{padding-top:8px}
    .tab-btn{gap:4px;color:var(--ink-2);font-size:12px;font-weight:550}
    .tab-btn .ico-wrap{width:58px;height:30px;border-radius:18px}
    .tab-btn.active .ico-wrap{background:var(--accent-soft)}
    .nav-badge{right:0;top:-2px}
    #settingsBackdrop .seg{grid-template-columns:repeat(2,1fr)}
    .sheet-body .seg .btn{min-height:40px}
    .sheet-body .field,.glass-reply-in,#threadReplyIn{font-size:16px}
    .glass-reply-in,#threadReplyIn{min-width:0;min-height:44px;flex:1;resize:none;line-height:1.45;border-radius:14px;padding:9px 12px;background:var(--ground)}
    .msg-entry{background:transparent;border-bottom:1px solid var(--line);border-radius:0;padding:6px 2px 18px;gap:10px}
    .msg-entry-hdr{font-size:13px;gap:10px;overflow-wrap:anywhere}
    .msg-entry-body{font-size:var(--reading-size,17px);line-height:1.65}
    #msgBackdrop .sheet-hdr{flex-wrap:wrap}
    #msgBackdrop .sheet-foot .btn{height:auto;min-height:44px;padding:8px;font-size:14px}
    #msgBackdrop .sheet-foot .grid2{grid-template-columns:2fr 3fr}
    #msgBackdrop .sheet-foot [title='Send Reply']{min-width:44px}
    #msgBackdrop .sheet-hdr>div:first-child{min-width:124px!important}
    #msgBackdrop .sheet-hdr .btn{width:38px;height:40px;padding:0}
    /* Conversation navigation stays separate from the scrolling transcript. */
    #vtBackdrop .sheet{background:var(--ground)}
    #vtBackdrop .sheet-hdr{padding:calc(8px + env(safe-area-inset-top)) 10px 4px 4px;border:0;gap:0;flex-wrap:nowrap}
    .backdrop{top:var(--visible-top,0px);bottom:auto;height:var(--visible-height,100dvh)}
    .sheet{max-height:92%}
    .sheet.full{height:100%;max-height:100%}
    .reader-heading{display:flex;align-items:center;flex:1;min-width:0}
    #vtBackdrop .sheet-hdr .btn{width:40px;min-width:40px;height:44px;padding:0;border:0;background:none;color:var(--ink-2);font-size:16px}
    #vtBackdrop .pane-tools{gap:0}
    #vtBackdrop .pane-heading{background:none;border:0;text-align:left;padding:0;gap:3px;color:var(--ink);cursor:pointer}
    .title-line{display:flex;align-items:center;max-width:100%;gap:4px}
    .title-line svg{flex-shrink:0}
    #sessionPicker:disabled svg{display:none}
    #sessionPicker[aria-expanded=true] svg{transform:rotate(180deg)}
    #vtMeta{max-width:100%;line-height:1.4}
    .pane-content{flex:1 1 auto;display:flex;flex-direction:column;min-height:0;position:relative}
    #paneMenu{position:absolute;right:12px;z-index:22;top:0;max-width:92%;padding:6px;background:var(--surface);border:1px solid var(--line);border-radius:18px;box-shadow:0 10px 30px #14251d24}
    #paneMenu button{width:100%;background:transparent;border:0;font-size:15px;height:46px;justify-content:flex-start;gap:12px}
    #paneMenu button:active,#vtBackdrop .pane-tools [aria-expanded=true]{background:var(--accent-soft);color:var(--accent)}
    .prompt-jump-item{font-size:15px;min-height:44px;flex-shrink:0}
    .glass-card .glass-body{font-size:15px;line-height:1.5}
    .glass-card .glass-act{min-height:40px;font-size:13px;border-color:transparent;padding-inline:14px}
    .glass-card .row-meta{overflow:hidden;white-space:nowrap}
    .glass-card .row-meta span{overflow:hidden;text-overflow:ellipsis}
    .glass-card .row-meta span:last-child{flex-shrink:0}
    .glass-card .glass-actions{align-items:flex-start}
    .thread-options summary{list-style:none}
    .thread-options summary::-webkit-details-marker{display:none}
    .thread-options[open]{flex:1}
    .thread-options[open] summary svg{transform:rotate(180deg)}
    .thread-options .glass-actions{margin-top:6px}
    .thread-card.is-unread{border-color:var(--line)}
    #mainView .row .row-meta{font:13px system-ui;flex-wrap:wrap;overflow-wrap:anywhere}
    #mainView .row .row-title{font-size:16px}
    #mainView .row{min-height:68px}
    .fab{bottom:calc(90px + env(safe-area-inset-bottom))}
    .sheet-body .seg .h-pick{padding-inline:4px;min-width:0}
    #readerTools:not([hidden]){display:flex;align-items:center;gap:10px;padding:6px 16px;font-size:14px}
    #readerTools span{flex:1}
    #readerTools .btn{height:40px;font-size:14px}
    #paneModeSeg{background:none;border-radius:0;margin:0;padding:0 14px;border-bottom:1px solid var(--line);gap:16px}
    #vtBackdrop #paneModeSeg .seg-opt{background:none;height:42px;border-radius:0;font-size:14px;font-weight:600;box-shadow:none}
    #vtBackdrop #paneModeSeg .active{box-shadow:inset 0 -2px var(--accent);color:var(--accent)}
    #vtBackdrop .pane-switcher{display:flex;flex-direction:column;position:absolute;inset:0 10px auto;max-height:70%;padding:8px;background:var(--surface);border:1px solid var(--line);border-radius:18px;box-shadow:0 12px 36px #061b1726;z-index:21}
    #vtBackdrop .pane-sw-pill{min-height:46px;flex-shrink:0;font-size:14px;border-radius:11px;border:0;padding:0 12px;overflow:hidden}
    .pane-sw-pill span:last-child{text-align:left;white-space:normal;overflow-wrap:anywhere;line-height:1.4;padding-block:8px}
    .agent-feed{gap:22px;padding:22px clamp(16px,5vw,26px) 24px;overscroll-behavior:contain}
    .agent-feed .af-asst,.agent-feed .af-user{font-size:var(--reading-size,17px)}
    .af-asst{line-height:1.62}
    .af-asst :is(h2,h3,h4){font-weight:600;letter-spacing:-.025em}
    .af-asst .agent-byline{display:flex;gap:6px;align-items:center;font-size:13px;color:var(--accent);font-weight:700;text-transform:capitalize}
    .af-asst .agent-byline+*{margin-block-start:.45em}
    .af-user{padding:11px 16px;border-radius:20px 20px 5px 20px}
    .af-tool,.af-activity,.af-code-wrap,.af-diff{border-radius:14px}
    .af-tool-hdr{min-height:46px}
    .af-code-hdr{font-size:12px;color:var(--ink-2)}
    .af-code-hdr button{min-height:32px}
    .af-tool-body,.af-diff-body{font-size:13px}
    .af-approval{margin:8px 12px 0;border-color:var(--line-strong);box-shadow:var(--glass-shadow);border-radius:18px}
    .feed-jump{color:var(--accent-ink);bottom:12px}
    #vtBackdrop .sheet-foot{background:var(--ground);border:0;padding:6px 12px calc(12px + env(safe-area-inset-bottom))}
    #vtPromptBar,#agentChipsBar{background:transparent;border:0;padding:4px 2px 8px}
    #vtPromptBar .btn,#agentChipsBar .chip{border-radius:20px;font-size:13px;padding-inline:14px;color:var(--ink-2);border-color:var(--line);background:var(--surface)}
    .message-box{display:flex;align-items:flex-end;gap:2px;background:var(--surface);border:1px solid var(--line-strong);border-radius:25px;padding:5px;box-shadow:0 3px 12px #12342209}
    .message-box:focus-within{border-color:var(--accent);box-shadow:0 0 0 3px var(--accent-soft)}
    #vtBackdrop .composer{flex:1;padding:10px 4px;border:0;background:none;line-height:1.45;min-height:44px}
    #vtBackdrop .message-box button{border:0;border-radius:50%;width:44px!important;height:44px!important}
    .message-box button:not(#vtSend){background:transparent;color:var(--ink-2)}
    .message-box svg{width:20px;height:20px}
    .reader-heading .pane-heading:disabled{opacity:1;color:var(--ink)}
    .reader-heading .pane-heading:disabled:active{background:none}
    .sheet-body .seg .sys-opt{justify-content:flex-start;gap:10px;font-size:14px}
    .sys-opt::before{content:'';width:16px;height:16px;border-radius:50%;background:var(--sample);border:1px solid #80808055}
    [data-sys='3']{--sample:#36816b}[data-sys='0']{--sample:#eb5e28}
    [data-sys='1']{--sample:#c9d5ed}[data-sys='2']{--sample:#22d3ee}
    .af-asst p,.msg-entry-body{text-wrap:pretty}
    #vtBackdrop .message-box:focus-within #vtSend{box-shadow:0 1px 5px #12342224}
    @media(max-width:360px){
      .scroll{padding-inline:12px}.hdr-tools{gap:0}.session-open{gap:8px;padding-left:10px}
      #vtBackdrop .sheet-hdr .btn{width:35px;min-width:35px}
      #nowFold,#nowAttention{font-size:12px}.now-search{gap:4px}
      .rail-body .session-card .squircle{width:32px;height:32px}
    }
    @media(max-height:520px){
      #vtBackdrop .sheet-foot{padding-block:4px}
      #vtBackdrop .sheet-hdr{padding-block:env(safe-area-inset-top) 0}
      #vtBackdrop #paneModeSeg .seg-opt{height:34px}
      #vtBackdrop .composer{max-height:24dvh}
    }
    "))

;; ── Ad-Hoc Loom Parts ────────────────────────────────────────────────────────

(defn part-btn [cls onclick label & [extra]]
  [:button (merge {:class (str "btn " cls) :onclick onclick} (or extra {})) label])

(defn part-sheet [id full? hdr-left hdr-right body foot]
  [:div {:class "backdrop" :id id :onclick (str "if(event.target===this)closeSheet('" id "')")}
   [:div {:class (if full? "sheet full" "sheet") :data-sheet id}
    (when (not full?) [:div {:class "grabber-hit" :data-dismiss id} [:div {:class "grabber"}]])
    [:div {:class "sheet-hdr"}
     hdr-left
     (or hdr-right (part-btn "sm" (str "closeSheet('" id "')") (icon-svg :x 15) {:aria-label "Close"}))]
    body
    (when foot [:div {:class "sheet-foot"} foot])]])

;; ── Loom Motifs ──────────────────────────────────────────────────────────────

(defn- motif-new-session []
  (part-sheet "newSessBackdrop" false
    [:strong {:style "font-size:16px"} "New Session"]
    nil
    [:div {:class "sheet-body"}
     [:div
      [:span {:class "lbl"} "Model / Harness"]
      [:div {:class "seg"}
       (part-btn "sm h-pick selected" "pickHarness('claude')" "Claude" {:data-h "claude"})
       (part-btn "sm h-pick" "pickHarness('agy')" "Agy" {:data-h "agy"})
       (part-btn "sm h-pick" "pickHarness('codex')" "Codex" {:data-h "codex"})
       (part-btn "sm h-pick" "pickHarness('gemini')" "Gemini" {:data-h "gemini"})
       (part-btn "sm h-pick" "pickHarness('opencode')" "OpenCode" {:data-h "opencode"})
       (part-btn "sm h-pick" "pickHarness('shell')" "Shell" {:data-h "shell"})]]
     [:div
      [:span {:class "lbl"} "Folder Path (existing or new)"]
      [:input {:class "field mono" :type "text" :id "nsPath" :placeholder "~/code/products/my-folder"}]
      [:div {:style "display:flex;gap:6px;flex-wrap:wrap;margin-top:6px"}
       (part-btn "sm mono" "setFolderBase('~/code/products/')" "~/code/products/")
       (part-btn "sm mono" "setFolderBase('~/projects/')" "~/projects/")
       (part-btn "sm mono" "setFolderBase('~/')" "~/")]]
     [:div
      [:span {:class "lbl"} "Or Pick Existing Project"]
      [:select {:class "field" :id "nsProject" :onchange "onPickProject()"}]]
     [:div
      [:span {:class "lbl"} "Name (optional)"]
      [:input {:class "field" :type "text" :id "nsName" :placeholder "Auto-named from folder"}]]
     [:div {:class "switch-row" :onclick "toggleYolo()"}
      [:div
       [:div {:style "font-size:14px;font-weight:700;display:flex;align-items:center;gap:6px"} (icon-svg :zap 15) "YOLO Mode"]
       [:div {:style "font-size:12px;color:var(--ink-2);margin-top:1px"} "Auto-approve tools & skip prompts"]]
      [:div {:class "sw" :id "yoloSwitch"}]]]
    (part-btn "accent lg" "launchNewSession()" "Launch Session")))

(defn- motif-thread-reader []
  (part-sheet "msgBackdrop" false
    [:div {:style "min-width:0;flex:1"}
     [:div {:id "msgTitle" :style "font-size:15px;font-weight:700;overflow:hidden;text-overflow:ellipsis;white-space:nowrap"} "Thread"]
     [:div {:id "msgMeta" :class "mono" :style "font-size:11px;color:var(--ink-3);margin-top:2px"}]]
    [:div {:style "display:flex;gap:6px"}
     (part-btn "sm" "summarizeOpenThread()" (icon-svg :sparkles 14) {:title "Summarize thread"})
     (part-btn "sm" "stepThread(-1)" (icon-svg :chevron-left 15) {:title "Previous"})
     (part-btn "sm" "stepThread(1)" (icon-svg :chevron-right 15) {:title "Next"})
     (part-btn "sm" "closeSheet('msgBackdrop')" (icon-svg :x 15) {:title "Close"})]
    [:div {:class "sheet-body" :id "msgThreadBody"}]
    [:div {:style "display:flex;flex-direction:column;gap:8px;width:100%"}
     [:div {:style "display:flex;gap:6px"}
      [:textarea {:class "field" :rows "1" :id "threadReplyIn" :placeholder "Write a reply…" :aria-label "Reply" :enterkeyhint "enter" :oninput "autoGrow(this)"}]
      (part-btn "accent sm" "replyOpenThread()" (icon-svg :send 15) {:title "Send Reply"})]
     [:div {:class "grid2"}
      (part-btn "" "archiveOpenThread()" (str (icon-svg :archive 15) " Archive"))
      (part-btn "accent" "dispatchOpenThread()" (str (icon-svg :zap 15) " Run with Claude"))]]))

(defn- motif-omnibar []
  (part-sheet "omniBackdrop" true
    [:strong {:style "font-size:16px"} "Search & Command"]
    nil
    [:div {:class "sheet-body"}
     [:div {:style "display:flex;gap:8px"}
      [:input {:class "field mono" :type "text" :id "omniIn"
               :placeholder "Search, (repl expr), /grep, +peer..."
               :oninput "onOmniInput()" :onkeydown "if(event.key==='Enter')runOmni()"}]
      (part-btn "accent" "runOmni()" "Run")]
     [:div {:style "display:flex;gap:6px;flex-wrap:wrap"}
      (part-btn "sm mono" "setOmni('(count (*tabs*))')" "tabs")
      (part-btn "sm mono" "setOmni('/ERROR')" "/ERROR")
      (part-btn "sm mono" "setOmni('(list-layouts)')" "layouts")
      (part-btn "sm mono" "setOmni('(save-layout! \"mobile\")')" "save")]
     [:div {:id "omniResults" :style "display:flex;flex-direction:column;gap:8px"}]]
    nil))

(defn- motif-vt-inspector []
  (part-sheet "vtBackdrop" true
    [:div {:class "reader-heading"}
     (part-btn "sm" "closeVt()" (icon-svg :chevron-left 22) {:title "Close" :aria-label "Back to sessions"})
     [:button {:class "pane-heading" :id "sessionPicker" :onclick "toggleSessions()" :aria-expanded "false" :aria-controls "paneSwitcherBar"}
      [:span {:class "title-line"}
     [:strong {:id "vtTitle" :style "font-size:16px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap"} "Session"] (icon-svg :chevron-down 15)]
      [:span {:id "vtMeta" :role "status"} "Connecting…"]]]
    [:div {:class "pane-tools"}
     (part-btn "sm" "toggleReaderTools()" "Aa" {:id "readerOptions" :title "Reading settings" :aria-expanded "false" :aria-controls "readerTools"})
     (part-btn "sm" "togglePaneMenu()" (icon-svg :more 21) {:id "paneMenuButton" :aria-label "Session options" :aria-controls "paneMenu" :aria-expanded "false"})]
    [:div {:class "pane-content"}
     [:div {:id "paneMenu" :hidden "hidden"}
      (part-btn "" "togglePaneMenu(false);togglePromptJump()" (str (icon-svg :message 17) "Jump to message") {:id "feedPromptJumpBtn"})
      (part-btn "" "togglePaneMenu(false);toggleSnapMode()" "Snapshot history" {:id "snapToggleBtn"})
      (part-btn "" "togglePaneMenu(false);togglePaneFreeze()" "Freeze session" {:id "vtFreezeBtn"})]
     [:div {:id "readerTools" :hidden "hidden"}
      [:span "Text size"]
      (part-btn "sm" "adjustReadingSize(-1)" "A−" {:aria-label "Smaller text"})
      [:output {:id "readingSize"} "17"]
      (part-btn "sm" "adjustReadingSize(1)" "A+" {:aria-label "Larger text"})
      (part-btn "sm" "adjustReadingSize(0)" "Reset")]
     [:div {:class "seg-pill" :id "paneModeSeg"}
      [:button {:class "seg-opt active" :id "modeFeedBtn" :onclick "setPaneViewMode('agent')"} (icon-svg :message 15) "Chat"]
      [:button {:class "seg-opt" :id "modeVtBtn" :onclick "setPaneViewMode('vt')"} (icon-svg :terminal 15) "Terminal"]]
     [:div {:class "pane-switcher" :id "paneSwitcherBar" :style "display:none"}]
     [:div {:class "prompt-jump-pop" :id "promptJumpPop"}]
     [:div {:id "snapBar" :style "display:none;padding:8px 14px;background:var(--sunken);border-bottom:1px solid var(--line);align-items:center;gap:10px;font-size:11px"}
      (part-btn "sm" "toggleSnapMode()" "Live" {:aria-label "Back to live session"})
      [:input {:type "range" :id "snapSlider" :min "0" :max "0" :value "0" :oninput "renderSelectedSnap()" :style "flex:1"}]
      [:span {:class "mono" :id "snapLabel"}]]
     [:div {:class "agent-feed" :id "agentFeed" :style "display:none" :onscroll "onFeedScroll()"}]
     [:button {:class "feed-jump" :id "feedJumpBtn" :onclick "jumpFeedBottom()"} "↓ Latest"]
     [:div {:class "vt-stage fit mono" :id "vtStage" :style "display:none"}
      [:div {:class "sel-banner" :id "vtSelBanner"} "Selection paused"]]
     [:div {:id "agentApprovalHost" :style "display:none"}]
     [:div {:class "af-chips" :id "agentChipsBar" :style "display:none"}]

     [:div {:class "keybar" :id "vtTermControls" :style "display:none"}
      (part-btn "sm mono" "toggleVtMode()" "FIT" {:id "vtModeBtn" :title "Toggle Mobile Fit / Desktop 1:1"})
      (part-btn "sm mono" "stepVtFont(-1)" "A-")
      (part-btn "sm mono" "stepVtFont(1)" "A+")
      (part-btn "sm mono" "sendKey('\\x1b')" "ESC")
      (part-btn "sm mono" "sendKey('\\t')" "TAB")
      (part-btn "sm mono" "sendKey('\\x03')" "^C")
      (part-btn "sm mono" "sendKey('\\x1b[D')" "←")
      (part-btn "sm mono" "sendKey('\\x1b[C')" "→")
      (part-btn "sm mono" "sendKey('\\x1b[A')" "↑")
      (part-btn "sm mono" "sendKey('\\x1b[B')" "↓")
      (part-btn "sm mono approve" "sendKey('y\\r')" "y")
      (part-btn "sm mono" "sendKey('\\r')" "RET")]]
    [:div {:class "compose-area"}
     [:div {:class "keybar" :id "vtPromptBar" :style "display:none"}]
     [:div {:class "message-box"}
     [:input {:type "file" :id "vtFileIn" :accept "image/*" :style "display:none" :onchange "uploadVtFile(this)"}]
     (part-btn "sm" "document.getElementById('vtFileIn').click()" (icon-svg :attach 17) {:id "vtAttach" :style "height:40px;width:36px;padding:0;font-size:15px" :title "Attach screenshot/photo"})
     [:textarea {:class "composer" :id "vtInput" :rows "1" :placeholder "Message agent or command..."
                 :aria-label "Message or command" :enterkeyhint "enter"
                 :oninput "autoGrow(this)"}]
     (part-btn "sm" "startVoice('vt')" (icon-svg :mic 16) {:style "height:40px;width:38px;padding:0" :title "Voice input"})
     (part-btn "accent" "sendVtLine()" (icon-svg :send 16) {:id "vtSend" :aria-label "Send" :style "height:40px;width:44px;padding:0" :title "Send"})]]))

(defn- motif-settings-sheet []
  (part-sheet "settingsBackdrop" false
    [:strong {:style "font-size:16px"} "Settings & Tools"]
    nil
    [:div {:class "sheet-body"}
     [:div
      [:span {:class "lbl"} "Appearance"]
      [:div {:class "seg"}
       (part-btn "sm sys-opt" "setSystem(3)" "Garden" {:data-sys "3"})
       (part-btn "sm sys-opt" "setSystem(0)" "Braun" {:data-sys "0"})
       (part-btn "sm sys-opt" "setSystem(1)" "Y2K" {:data-sys "1"})
       (part-btn "sm sys-opt" "setSystem(2)" "Aero" {:data-sys "2"})]]
     [:div
      [:div {:id "hostHealth" :class "row-sub mono" :style "margin-bottom:12px"}]
      [:span {:class "lbl"} "Workspace Tools"]
      [:div {:class "group" :style "margin-bottom:0"}
       [:div {:class "row" :onclick "closeSheet('settingsBackdrop');openPeers()"}
        [:div {:class "squircle shell"} (icon-svg :users 17)]
        [:div {:class "row-body"}
         [:div {:class "row-title"} "Share & Peer REPLs"]
         [:div {:class "row-sub" :id "settingsPeersSub"} "Manage workstation grants & connected peers"]]
        [:span {:class "chev"} (icon-svg :chevron-right 16)]]
       [:div {:class "row" :onclick "closeSheet('settingsBackdrop');openPeek('ROSTER.ec.org')"}
        [:div {:class "squircle shell"} (icon-svg :file 17)]
        [:div {:class "row-body"}
         [:div {:class "row-title"} "File Peek & Org Cells"]
         [:div {:class "row-sub"} "Inspect ROSTER.ec.org or run live cells"]]
        [:span {:class "chev"} (icon-svg :chevron-right 16)]]
       [:div {:class "row" :onclick "closeSheet('settingsBackdrop');apiPost({op:'refresh-inbox'}).then(()=>{toast('Inbox synced');refresh(true);})"}
        [:div {:class "squircle shell"} (icon-svg :refresh 17)]
        [:div {:class "row-body"}
         [:div {:class "row-title"} "Sync Station Inbox"]
         [:div {:class "row-sub"} "Pull latest threads from Station"]]
        [:span {:class "chev"} (icon-svg :chevron-right 16)]]]]
     [:div {:id "settingsNativeSec" :style "display:none"}
      [:span {:class "lbl"} "Device & Connection"]
      [:div {:class "group" :style "margin-bottom:0"}
       [:div {:class "row" :onclick "closeSheet('settingsBackdrop');openNativeSheet()"}
        [:div {:class "squircle claude"} (icon-svg :smartphone 17)]
        [:div {:class "row-body"}
         [:div {:class "row-title"} "Enchant Device Runtime"]
         [:div {:class "row-sub"} "Datoms, floating bubble, biometric & haptics"]]
        [:span {:class "chev"} (icon-svg :chevron-right 16)]]
       [:div {:class "row" :onclick "nativeChangeServer()"}
        [:div {:class "squircle shell"} (icon-svg :server 17)]
        [:div {:class "row-body"}
         [:div {:class "row-title"} "Change Workstation Server"]
         [:div {:class "row-sub" :id "settingsServerUrl"} "Switch Tailnet URL or re-pair"]]
        [:span {:class "chev"} (icon-svg :chevron-right 16)]]
       [:div {:class "row" :onclick "nativeTestNotif()"}
        [:div {:class "squircle shell"} (icon-svg :bell 17)]
        [:div {:class "row-body"}
         [:div {:class "row-title"} "Send Test Notification"]
         [:div {:class "row-sub"} "Verify lock-screen reply & quick actions"]]
        [:span {:class "chev"} (icon-svg :chevron-right 16)]]
       [:div {:class "row" :onclick "nativeCheckUpdate()"}
        [:div {:class "squircle shell"} (icon-svg :download 17)]
        [:div {:class "row-body"}
         [:div {:class "row-title"} "Check for App Update"]
         [:div {:class "row-sub" :id "settingsVerSub"} "Compare installed APK with workstation"]]
        [:span {:class "chev"} (icon-svg :chevron-right 16)]]]]]
    nil))

(defn- motif-peek []
  (part-sheet "peekBackdrop" true
    [:strong {:id "peekTitle" :style "font-size:15px"} "File Peek"]
    [:div {:style "display:flex;gap:6px"}
     (part-btn "sm mono" "openPeek('ROSTER.ec.org')" "Roster")
     (part-btn "sm mono" "openPeek('~/.local/state/loom-mux/copilot.bl.org')" "Prism")
     (part-btn "sm" "closeSheet('peekBackdrop')" (icon-svg :x 15))]
    [:div {:class "sheet-body" :style "gap:10px"}
     [:div {:style "display:flex;gap:8px"}
      [:input {:class "field mono" :type "text" :id "peekPathIn" :placeholder "ROSTER.ec.org or /path/to/file.ec.org" :onkeydown "if(event.key==='Enter')openPeek(this.value)"}]
      (part-btn "accent" "openPeek(document.getElementById('peekPathIn').value)" "Open")]
     [:div {:id "peekBody" :class "hero-quote mono" :style "max-height:66vh;overflow:auto;white-space:pre-wrap;font-size:12px;line-height:1.5"} "Loading..."]]
    nil))

(defn- motif-share-sheet []
  (part-sheet "shareBackdrop" false
    [:strong {:style "font-size:15px"} "Share into Loomux"]
    nil
    [:div {:class "sheet-body" :style "gap:10px"}
     [:div {:id "sharePreview" :class "hero-quote mono" :style "max-height:140px;overflow:auto;white-space:pre-wrap;font-size:12px"} ""]
     [:div {:id "shareBadge" :class "mono" :style "font-size:11px;color:var(--ink-2)"} ""]
     [:div {:style "display:flex;flex-wrap:wrap;gap:8px"}
      (part-btn "accent" "routeShare('active')" "Active Session")
      (part-btn "sm" "routeShare('copilot')" "Prism")
      (part-btn "sm" "routeShare('inbox')" "Inbox")
      (part-btn "sm" "routeShare('team-machine')" "Team Machine")]]
    nil))

(defn- motif-native-sheet []
  (part-sheet "nativeBackdrop" false
    [:strong {:style "font-size:15px"} "Enchant Device Runtime"]
    nil
    [:div {:class "sheet-body" :style "gap:10px"}
     [:div {:id "nativeStats" :class "hero-quote mono" :style "font-size:12px;white-space:pre-wrap;max-height:160px;overflow:auto"} "Loading on-device Enchant stats..."]
     [:div {:style "display:flex;flex-wrap:wrap;gap:8px"}
      (part-btn "accent" "nativeToggleOverlay()" "Floating Bubble")
      (part-btn "sm" "nativeSyncNow()" "Sync init.ec + Datoms")
      (part-btn "sm" "nativeTestBio()" "Biometric Gate")
      (part-btn "sm" "startVoice('copilot')" "Voice to Prism")]
     [:div {:style "display:flex;flex-wrap:wrap;gap:6px"}
      (part-btn "sm mono" "nativeHaptic('blocked')" "Blocked")
      (part-btn "sm mono" "nativeHaptic('urgent')" "Urgent")
      (part-btn "sm mono" "nativeHaptic('done')" "Done")
      (part-btn "sm mono" "nativeHaptic('approve')" "Approve")]]
    nil))

(defn- motif-peers-sheet []
  (part-sheet "peersBackdrop" true
    [:strong {:style "font-size:15px"} "Share & Peer REPLs"]
    [:div {:style "display:flex;gap:6px"}
     (part-btn "sm" "setPeersTab('mine')" "Share Mine")
     (part-btn "sm" "setPeersTab('peers')" "Peers")
     (part-btn "sm" "closeSheet('peersBackdrop')" (icon-svg :x 15))]
    [:div {:class "sheet-body" :id "peersBody" :style "gap:10px"}]
    nil))

;; ── Client Engine ────────────────────────────────────────────────────────────

(def ^:private js-icons-map
  (str "const ICONS={"
       (join "," (map (fn [[k v]] (str "'" (name k) "':\"" v "\"")) svg-paths))
       "};\n"
       "function ico(n,sz){const s=sz||15;return `<svg class='ic' width='${s}' height='${s}' viewBox='0 0 24 24' fill='none' stroke='currentColor' stroke-width='1.85' stroke-linecap='round' stroke-linejoin='round' aria-hidden='true'>${ICONS[n]||''}</svg>`;}\n"))

(def ^:private loom-js
  (str
    js-icons-map
    "const SYSTEMS=[{id:'cassette-braun',lbl:'BRAUN'},{id:'y2k-silver',lbl:'Y2K'},{id:'frutiger-aero',lbl:'AERO'},{id:'garden',lbl:'Garden'}];
let sysIdx=3,state={tabs:[],triage:[],messages:[],projects:[],peers:[],session:'',backend:{}};
let tailnetSync={connected:false,tx:0,sessions:[],threads:[],counts:{}},tailnetES=null,openReplyThreadId=null;
async function tailnetAct(payload,msg){
  haptic('light');
  try{
    const r=await fetch('/api/tailnet/action?format=json',{method:'POST',headers:{'Content-Type':'application/json','Accept':'application/json'},body:JSON.stringify(payload)});
    const d=await r.json();
    if(d&&d.ok){if(msg)toast(msg);refresh(false);}
    else toast((d&&d.error)||'Action failed');
    return d;
  }catch(_){toast('Sync offline');return {ok:false};}
}
function applyTailnetPayload(evName,payload){
  if(!payload||typeof payload!=='object')return;
  if(payload.tx)tailnetSync.tx=payload.tx;
  if(payload.counts)tailnetSync.counts=payload.counts;
  if(evName==='snapshot'||payload.mode==='full'){
    if(Array.isArray(payload.sessions))tailnetSync.sessions=payload.sessions;
    if(Array.isArray(payload.threads))tailnetSync.threads=payload.threads;
  }else if(payload.mode==='delta'||evName==='datoms'){
    const sMap=new Map((tailnetSync.sessions||[]).map(s=>[s['entity-id']||('session/'+s.id),s]));
    const tMap=new Map((tailnetSync.threads||[]).map(t=>[t['entity-id']||('thread/'+t.id),t]));
    (payload['removed-ids']||[]).forEach(eid=>{sMap.delete(eid);tMap.delete(eid);});
    (payload['sessions-changed']||[]).forEach(s=>sMap.set(s['entity-id']||('session/'+s.id),s));
    (payload['threads-changed']||[]).forEach(t=>tMap.set(t['entity-id']||('thread/'+t.id),t));
    tailnetSync.sessions=Array.from(sMap.values());
    tailnetSync.threads=Array.from(tMap.values());
  }
  const sp=document.getElementById('syncPill');
  if(sp){sp.className='sync-pill live mono';sp.innerHTML=`<span class='led'></span>LIVE`;}
  lastRenderSig='';
  if(!document.activeElement?.matches('input,textarea,select'))render(false);
}
function connectTailnetStream(){
  if(typeof EventSource==='undefined')return;
  try{if(tailnetES)tailnetES.close();}catch(_){}
  const qs=tailnetSync.tx>0?`?format=json&since_tx=${tailnetSync.tx}`:'?format=json';
  const es=new EventSource('/api/tailnet/stream'+qs);
  tailnetES=es;
  es.onopen=()=>{tailnetSync.connected=true;};
  es.addEventListener('snapshot',e=>{tailnetSync.connected=true;try{applyTailnetPayload('snapshot',JSON.parse(e.data));}catch(_){}});
  es.addEventListener('datoms',e=>{tailnetSync.connected=true;try{applyTailnetPayload('datoms',JSON.parse(e.data));}catch(_){}});
  es.onerror=()=>{
    tailnetSync.connected=false;
    const sp=document.getElementById('syncPill');
    if(sp){sp.className='sync-pill mono';sp.innerHTML=`<span class='led idle'></span>Auto`;}
  };
}
function toggleCardReply(tid){
  openReplyThreadId=(openReplyThreadId===tid?null:tid);
  lastRenderSig='';render(true);
  if(openReplyThreadId){setTimeout(()=>{const el=document.getElementById('reply-in-'+tid);if(el)el.focus();},40);}
}
async function submitCardReply(tid,msgId,topic,title){
  const el=document.getElementById('reply-in-'+tid);
  const txt=el?el.value.trim():'';
  if(!txt)return;
  if(el.readOnly)return;
  el.readOnly=true;
  const result=await tailnetAct({op:'thread/reply','thread-id':tid,'msg-id':msgId,topic:topic,title:title,text:txt},'Reply sent');
  el.readOnly=false;
  if(result?.ok&&openReplyThreadId===tid){openReplyThreadId=null;render(true);}
}
async function replyOpenThread(){
  const el=document.getElementById('threadReplyIn');
  const t=threadsCache.find(thread=>String(thread.id)===el.dataset.thread);
  if(!t)return;
  const txt=el?el.value.trim():'';
  if(!txt)return;
  if(el.readOnly)return;
  el.readOnly=true;
  const latest=(t.msgs&&t.msgs.length)?t.msgs[t.msgs.length-1]:{};
  const result=await tailnetAct({op:'thread/reply','thread-id':t.id,'msg-id':latest.id||t.id,topic:t.topic,title:t.title,text:txt},'Reply sent');
  el.readOnly=false;
  if(result?.ok){
    threadDrafts.delete(String(t.id));
    if(el.dataset.thread===String(t.id)&&el.value.trim()===txt){el.value='';autoGrow(el);}
  }
}
function runSessionQuickAction(paneId,tabId,host,op,keys,label){
  const p={op:op,target:paneId,'tab-id':tabId,host:host||'local'};
  if(keys)p.keys=keys;
  tailnetAct(p,label||op);
}
let activeTab='triage',inboxFilter='all',openPane=null,threadsCache=[],openThreadIdx=-1,vtTimer=null,selHarness='claude',yoloOn=false;
let lastRenderSig='',toastTimer=null,undoAction=null,vtFontSize=11.5,vtMode='fit';
const expandedBlocks=new Set();

try{const fs=parseFloat(localStorage.getItem('loom-vt-fs')||'11.5');if(fs>=9&&fs<=18)vtFontSize=fs;}catch(_){}
document.documentElement.style.setProperty('--vt-fs',vtFontSize+'px');

function haptic(kind){
  try{
    if(window.LoomuxNative){
      if(window.LoomuxNative.haptic&&['blocked','urgent','done','approve'].includes(kind)){window.LoomuxNative.haptic(kind);return;}
      if(window.LoomuxNative.vibrate){window.LoomuxNative.vibrate(kind==='light'?10:kind==='heavy'?28:16);return;}
    }
    if(navigator.vibrate)navigator.vibrate(kind==='light'?10:18);
  }catch(_){}
}

function toast(m,undoFn){
  const e=document.getElementById('toast');
  clearTimeout(toastTimer);
  undoAction=undoFn||null;
  e.innerHTML=`<span>${esc(m)}</span>`+(undoFn?`<button class='toast-undo' onclick='triggerUndo()'>Undo</button>`:'');
  e.classList.add('show');
  toastTimer=setTimeout(()=>{e.classList.remove('show');undoAction=null;},undoFn?4200:1800);
}
function triggerUndo(){
  const fn=undoAction;undoAction=null;
  document.getElementById('toast').classList.remove('show');
  haptic('light');
  if(fn)fn();
}

function closeSheet(id){
  if(id==='vtBackdrop'&&openPane){closeVt();return;}
  const bd=document.getElementById(id);
  if(bd)bd.classList.remove('open');
}
function setSystem(idx){
  sysIdx=((idx%SYSTEMS.length)+SYSTEMS.length)%SYSTEMS.length;
  applySystem();
  document.querySelectorAll('.sys-opt').forEach(b=>b.classList.toggle('selected',Number(b.dataset.sys)===sysIdx));
  try{localStorage.setItem('loom-cari-sys',String(sysIdx));}catch(_){}
  haptic('light');
}
try{const sv=parseInt(localStorage.getItem('loom-cari-sys')||'3',10);if(sv>=0&&sv<SYSTEMS.length)sysIdx=sv;}catch(_){}
function applySystem(){
  const root=document.documentElement;
  root.setAttribute('data-system',SYSTEMS[sysIdx].id);
  document.querySelector('meta[name=theme-color]').content=getComputedStyle(root).getPropertyValue('--ground').trim();
}
applySystem();
matchMedia('(prefers-color-scheme: dark)').addEventListener?.('change',applySystem);

function openSettings(){
  const hh=state.host_health;
  document.getElementById('hostHealth').textContent=hh?`RAM ${hh.mem_pct}% · ${hh.mem_avail_gb}G free · PSI ${hh.psi_mem}%`:'';
  haptic('light');
  document.querySelectorAll('.sys-opt').forEach(b=>b.classList.toggle('selected',Number(b.dataset.sys)===sysIdx));
  const natSec=document.getElementById('settingsNativeSec');
  if(natSec)natSec.style.display=(window.LoomuxNative&&window.LoomuxNative.isNative&&window.LoomuxNative.isNative())?'block':'none';
  if(window.LoomuxNative){
    const su=document.getElementById('settingsServerUrl');
    if(su&&window.LoomuxNative.getServerUrl)su.textContent=window.LoomuxNative.getServerUrl()||'Not paired';
    const sv=document.getElementById('settingsVerSub');
    if(sv&&window.LoomuxNative.getAppVersionName)sv.textContent='Installed v'+window.LoomuxNative.getAppVersionName();
  }
  const ps=document.getElementById('settingsPeersSub');
  if(ps){
    const inv=(state.invites||[]).filter(i=>!i.connected).length;
    const pc=(state.peers||[]).length;
    ps.textContent=inv?(inv+' pending invite'+(inv>1?'s':'')):pc?(pc+' connected peer'+(pc>1?'s':'')):'Manage workstation grants & connected peers';
  }
  document.getElementById('settingsBackdrop').classList.add('open');
}
function nativeChangeServer(){closeSheet('settingsBackdrop');if(window.LoomuxNative&&window.LoomuxNative.changeServer)window.LoomuxNative.changeServer();}
function nativeTestNotif(){closeSheet('settingsBackdrop');if(window.LoomuxNative&&window.LoomuxNative.testNotification){window.LoomuxNative.testNotification();toast('Test notification sent');}}
function nativeCheckUpdate(){closeSheet('settingsBackdrop');if(window.LoomuxNative&&window.LoomuxNative.checkForUpdate){window.LoomuxNative.checkForUpdate();}else checkAppUpdate();}

function setTab(t){
  if(activeTab!==t)haptic('light');
  activeTab=t;lastRenderSig='';
  document.querySelector('.scroll').scrollTop=0;
  document.querySelectorAll('.tab-btn').forEach(b=>b.classList.remove('active'));
  const nb=document.getElementById('nav-'+t);if(nb)nb.classList.add('active');
  document.getElementById('fabBtn').style.display=(t==='projects'?'grid':'none');
  render(true);
}

let lastBootId=null,appUpdateInfo=null;
async function checkAppUpdate(){
  try{
    const r=await fetch('/api/app-version',{cache:'no-store'});
    const info=await r.json();
    if(info&&info.ok&&window.LoomuxNative&&window.LoomuxNative.getAppVersionCode){
      const cur=Number(window.LoomuxNative.getAppVersionCode()||0);
      if(Number(info.versionCode||0)>cur){appUpdateInfo=info;showUpdateBar(info);}
    }
  }catch(_){}
}
function showUpdateBar(info){
  let bar=document.getElementById('loomuxUpdBar');
  if(!bar){
    bar=document.createElement('div');bar.id='loomuxUpdBar';
    bar.style.cssText='position:fixed;top:env(safe-area-inset-top,0px);left:10px;right:10px;z-index:9999;background:var(--accent,#eb5e28);color:var(--accent-ink,#111);border-radius:10px;padding:10px 14px;display:flex;align-items:center;justify-content:space-between;gap:10px;font-weight:700;font-size:13px;box-shadow:0 6px 20px rgba(0,0,0,.35)';
    document.body.appendChild(bar);
  }
  bar.innerHTML='<span>Update v'+esc(info.versionName||info.versionCode)+' available</span><span style=\"display:flex;gap:8px\"><button id=\"loomuxUpdGo\" style=\"background:#111;color:#fff;border:none;border-radius:6px;padding:6px 12px;font-weight:700;font-size:12px\">Install</button><button id=\"loomuxUpdDis\" style=\"background:transparent;color:inherit;border:none;font-size:16px;padding:0 4px\">×</button></span>';
  document.getElementById('loomuxUpdGo').onclick=()=>{
    if(window.LoomuxNative&&window.LoomuxNative.installUpdate){bar.querySelector('span').textContent='Downloading update...';window.LoomuxNative.installUpdate(info.apkUrl||'/loomux.apk');}
    else location.href=info.apkUrl||'/loomux.apk';
  };
  document.getElementById('loomuxUpdDis').onclick=()=>bar.remove();
}
window.__loomuxUpdateProgress=function(pct,msg){
  const bar=document.getElementById('loomuxUpdBar');
  if(bar){const sp=bar.querySelector('span');if(sp)sp.textContent=msg||(pct>=0?('Downloading '+pct+'%...'):'Update ready');}
};
setTimeout(checkAppUpdate,1500);

async function apiPost(b){const r=await fetch('/api/action',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(b)});return r.json();}
let stateRequest=0;
let connOffline=false,connFails=0,prevPaneStates={};
function setConnState(ok){
  const b=document.getElementById('connBanner');
  if(ok){
    connFails=0;
    if(connOffline){connOffline=false;if(b)b.style.display='none';render(true);toast('Back online');}
  }else{
    connFails++;
    if(!connOffline){connOffline=true;if(b)b.style.display='flex';briefChoice=null;render(true);}
  }
}
function notifyStateTransitions(items){
  const hasPrev=Object.keys(prevPaneStates).length>0;
  const next={};
  (items||[]).forEach(it=>{
    const id=String(it.pane_id||it.tab_id||'');
    const key=JSON.stringify([it.host||'local',id]);
    const st=String(it.state||'idle');
    next[key]=st;
    if(hasPrev&&prevPaneStates[key]&&prevPaneStates[key]!==st&&(st==='blocked'||(prevPaneStates[key]==='working'&&st==='done'))){
      if(window.LoomuxNative&&window.LoomuxNative.notify){
        try{
          window.LoomuxNative.notify(
            st==='blocked'?('Needs input · '+(it.tab_name||'Agent')):('Finished · '+(it.tab_name||'Agent')),
            it.summary||lastLine(it.preview||''),
            id
          );
        }catch(_){}
      }
    }
  });
  prevPaneStates=next;
}
async function refresh(force){
  const ticket=++stateRequest;
  try{
    const r=await fetch('/api/state',{cache:'no-store'});
    if(!r.ok)throw new Error('http '+r.status);
    const data=await r.json();
    if(ticket!==stateRequest)return;
    if(!data||data.ok===false)throw Error('Unavailable');
    state=data;
    setConnState(true);
    if(state&&state.boot_id){
      if(lastBootId&&lastBootId!==state.boot_id){
        lastBootId=state.boot_id;toast('Server upgraded · syncing...');
        setTimeout(()=>location.reload(),400);return;
      }
      lastBootId=state.boot_id;
    }
    document.getElementById('connDot').className='led';
    notifyStateTransitions(state.triage||[]);
    if(openPane){
      const current=state.triage?.find(x=>samePane(x,openPane));
      if(current?.tab_name&&current.tab_name!==openPane.name){
        openPane.name=current.tab_name;
        document.getElementById('vtTitle').textContent=current.tab_name;
      }
      if(openPane.viewMode==='vt')openPane.needsInput=samePaneNeedsInput(openPane);
      renderPaneSwitcher();syncFreezeBtn();
    }
    buildThreads();
    if(document.activeElement?.id==='nowSearch'||!document.activeElement?.matches('input,select,textarea'))render(!!force);
  }catch(_){
    if(ticket!==stateRequest)return;
    document.getElementById('connDot').className='led err';
    setConnState(false);
  }
}

function hydrateFromLocalDatoms(){
  try{
    if(!(window.LoomuxNative&&window.LoomuxNative.evalLocal))return;
    const rawS=window.LoomuxNative.evalLocal('(ec.json/encode {:sessions (loomux.mobile/sessions) :inbox (loomux.mobile/inbox)})');
    const parsed=JSON.parse(rawS);
    if(parsed&&((parsed.sessions&&parsed.sessions.length)||(parsed.inbox&&parsed.inbox.length))){
      if(!state.triage||!state.triage.length){
        state.triage=(parsed.sessions||[]).map(s=>({
          pane_id:s.id,tab_id:s.id,tab_name:s.title||'Session',harness:s.harness||'shell',
          project:s.project||'',state:s.state||'idle',summary:s.summary||'',preview:s.preview||'',bucket:'active',host:'local'
        }));
      }
      if(!state.messages||!state.messages.length){
        state.messages=(parsed.inbox||[]).map(m=>({
          id:m.id,thread:m.id,sender:m.from||'Station',title:m.title||'Message',body:m.body||'',topic:'cached',created:Date.now()
        }));
      }
      buildThreads();render(true);
    }
  }catch(_){}
}

function esc(s){return String(s||'').replace(/[&<>\"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','\"':'&quot;',\"'\":'&#39;'}[c]));}
function cleanSnippet(s){return String(s||'').replace(/[#*`>_~\\[\\]]+/g,'').replace(/\\s+/g,' ').trim();}
function lastLine(s){const ls=String(s||'').split('\\n').map(x=>x.trim()).filter(Boolean);return ls.length?ls[ls.length-1]:'Ready — tap to open';}
function initials(name){const s=String(name||'?').trim();return s.slice(0,2).toUpperCase();}
function harnessCode(h){return ({claude:'CL',agy:'AG',codex:'CX',gemini:'GM',opencode:'OC',shell:'SH'})[h||'shell']||'SH';}
function isAgentHarness(h){return h&&h!=='shell';}
function ledCls(st){return st==='blocked'?'warn':st==='working'?'info pulse':st==='stuck'?'err':st==='done'?'':'idle';}
function stateLabel(it){
  if(it&&(it.frozen||it.state==='frozen'))return '❄ FROZEN';
  if(it.state==='blocked')return 'needs you';
  if(it.state==='stuck')return 'stuck';
  if(it.state==='done')return 'done';
  if(it.state==='working')return 'working';
  if(it.harness&&it.harness!=='shell')return 'ready';
  if(it.fg_proc)return 'running';
  return 'idle';
}
function stateCls(it){
  if(it&&(it.frozen||it.state==='frozen'))return 'frozen';
  if(it.state==='idle'&&it.harness&&it.harness!=='shell')return 'ready';
  if(it.state==='idle'&&it.fg_proc)return 'working';
  return it.state||'idle';
}
function topTopic(t){return String(t||'general').split('/')[0];}
function relTime(ms){
  if(!ms)return '';
  const diff=Math.max(0,Date.now()-Number(ms));
  const m=Math.floor(diff/60000);
  if(m<1)return 'now';if(m<60)return m+'m';
  const h=Math.floor(m/60);if(h<24)return h+'h';
  return Math.floor(h/24)+'d';
}

function buildThreads(){
  const map={};
  (state.messages||[]).forEach(m=>{
    const tid=m.thread||m.id;
    if(!map[tid])map[tid]={id:tid,title:m.title||'(untitled)',topic:m.topic||'general',kind:m.kind||'message',latest:0,msgs:[]};
    const t=map[tid];t.msgs.push(m);
    if(m.kind==='task')t.kind='task';
    const ts=Number(m.created||0);
    if(ts>=t.latest){t.latest=ts;t.lastSender=m.sender;t.lastBody=m.body;if(m.title)t.title=m.title;}
  });
  Object.values(map).forEach(t=>t.msgs.sort((a,b)=>Number(a.created||0)-Number(b.created||0)));
  threadsCache=Object.values(map).sort((a,b)=>b.latest-a.latest);
}

function updateTabBadges(){
  const activeItems=(state.triage||[]).filter(x=>(x.bucket||'active')==='active');
  const blockedCnt=activeItems.filter(x=>railStatus(x)==='needs-you').length+(state.notifications||[]).length;
  const today=document.getElementById('badge-today'),needs=(state.outcomes||[]).filter(r=>r.state==='decision').length;
  if(today){today.textContent=needs||'';today.style.display=needs?'inline-flex':'none'}
  const bNow=document.getElementById('badge-triage');
  if(bNow){bNow.textContent=blockedCnt>9?'9+':String(blockedCnt);bNow.classList.toggle('show',blockedCnt>0);bNow.classList.add('warn');}
  const inCnt=threadsCache.length;
  const bIn=document.getElementById('badge-inbox');
  if(bIn){bIn.textContent=inCnt>99?'99+':String(inCnt);bIn.classList.toggle('show',inCnt>0);}
}

// Follow the server's Work rail order. Older peers only expose tab IDs.
let nowMode='project', nowQuery='', nowGroups=[], openActions='';
const foldedGroups=new Set();
try{if(localStorage.getItem('loom-now-mode')==='status')nowMode='status';}catch(_){}
function railStatus(it){
  if(it.bucket==='parked'||it.bucket==='archived')return it.bucket;
  if(it.state==='error'||it.watchdog_reason)return 'needs-you';
  if(it.rail_status&&it.rail_status!=='parked'&&it.rail_status!=='archived')return it.rail_status;
  return (['blocked','stuck'].includes(it.state)?'needs-you':it.state==='working'?'running':'idle');
}
function sessionKey(it){return JSON.stringify([it.host||'local',String(it.pane_id)]);}
function groupedSessions(){
  const query=nowQuery.trim().toLowerCase();
  const mode=query?'search':nowMode;
  const groups=new Map();
  const labels={'needs-you':'Needs you',running:'Running',idle:'Idle',parked:'Parked'};
  const items=(state.triage||[]).filter(it=>{
    const status=railStatus(it);
    if(status==='archived')return false;
    if(query)return [it.tab_name,it.project,it.host,it.harness,it.state,labels[status],it.summary,it.park_note,it.cwd]
      .some(s=>String(s||'').toLowerCase().includes(query));
    if(mode==='project')return true;
    return mode==='parked'?status==='parked':status!=='parked';
  });
  if(mode==='project'){
    const order=it=>it.project_order??-(Number(String(it.tab_id||'').replace(/^t/,''))||0);
    items.sort((a,b)=>Number((a.host||'local')!=='local')-Number((b.host||'local')!=='local')||order(a)-order(b));
  }
  for(const it of items){
    const status=railStatus(it);
    const project=it.project?.trim()||'No project';
    const remote=it.host&&it.host!=='local';
    const title=mode==='project'?(remote?it.host+' · ':'')+project:labels[status];
    const key=JSON.stringify([mode,mode==='project'?it.host||'local':'',title]);
    if(!groups.has(key))groups.set(key,{key,title,status,items:[]});
    groups.get(key).items.push(it);
  }
  const result=Array.from(groups.values());
  if(mode==='project'){
    for(const g of result)g.items.sort((a,b)=>Number(a.bucket==='parked')-Number(b.bucket==='parked'));
  }else{
    const rank=Object.keys(labels);
    result.sort((a,b)=>rank.indexOf(a.status)-rank.indexOf(b.status));
  }
  return result;
}
function changeNow(mode){
  if(mode!=='parked'){
    try{localStorage.setItem('loom-now-mode',mode);}catch(_){}
  }
  nowMode=mode;
  document.getElementById('nowSearch').value='';
  filterNow('');
}
function filterNow(text){
  nowQuery=text;openActions='';
  document.querySelector('.scroll').scrollTop=0;
  render(true);
}
function foldNow(index){
  const groups=index==null?nowGroups:[nowGroups[index]];
  const fold=groups.some(g=>!foldedGroups.has(g.key));
  for(const g of groups)fold?foldedGroups.add(g.key):foldedGroups.delete(g.key);
  render(true);
}
function toggleSessionActions(key){
  openActions=openActions===key?'':key;
  render(true);
}
function syncNowBar(){
  const query=nowQuery.trim();
  nowGroups=groupedSessions();
  const all=state.triage||[];
  const parked=all.filter(it=>it.bucket==='parked').length;
  const needs=all.filter(it=>railStatus(it)==='needs-you').length;
  document.getElementById('parkedCount').textContent=parked;
  document.querySelectorAll('[data-now-mode]').forEach(b=>{
    const selected=b.dataset.nowMode===(query?'status':nowMode);
    b.classList.toggle('active',selected);
    b.setAttribute('aria-pressed',String(selected));
  });
  const fold=document.getElementById('nowFold');
  fold.disabled=!nowGroups.length;
  fold.textContent=nowGroups.some(g=>!foldedGroups.has(g.key))?'Collapse':'Expand';
  const attention=document.getElementById('nowAttention');
  attention.hidden=!needs||!!query;
  attention.textContent=needs+' need'+(needs===1?'s':'')+' you';
}
function focusNeeds(){
  foldedGroups.delete(JSON.stringify(['status','','Needs you']));
  changeNow('status');
}


let briefFilter='All',briefId=null,briefChoice=null;
let savingDecision=null;
function chooseAnswer(index){
 const r=(state.outcomes||[]).find(x=>x.id===briefId);
 briefChoice=index===null||!r?null:{id:r.id,version:r.version,value:r.choices[index]};
 haptic('light');render(true);
}
async function sendAnswer(version){
 const row=(state.outcomes||[]).find(r=>r.id===briefId);
 if(connOffline||savingDecision||!row||row.state!=='decision'||row.version!==version||briefChoice?.id!==row.id||briefChoice.version!==version||!row.choices?.includes(briefChoice.value))return toast('The decision changed. Refresh first.');
 const choice=briefChoice.value;briefChoice=null;savingDecision=row.id;render(true);
 try{
  const r=await fetch('/api/action',{method:'POST',headers:{'Content-Type':'application/json','X-Stellar-Decision':'1'},
    body:JSON.stringify({op:'outcome-answer',id:row.id,version,choice})});
  if(!(await r.json()).ok)throw Error();
  toast('Confirming with Stellar…');
  for(let i=0;i<8;i++){
   await new Promise(resolve=>setTimeout(resolve,750));await refresh(true);
   const updated=(state.outcomes||[]).find(x=>x.id===row.id);
   if(updated?.answer===choice){haptic('done');toast('Decision recorded');return}
  }
 }catch(_){}finally{savingDecision=null;render(true)}
 toast('Could not confirm. Check the task before retrying.');
}
function promptAnswer(r){
 if(connOffline)return '<p>Reconnect to decide.</p>';
 if(savingDecision)return '<p>Confirming your decision…</p>';
 if(briefChoice&&(briefChoice.id!==r.id||briefChoice.version!==r.version||!r.choices?.includes(briefChoice.value)))briefChoice=null;
 if(!r.choices?.length)return '<p>Choose an answer in Prism on your workstation.</p>';
 if(briefChoice!==null)return `<p>Continue with <b>${esc(briefChoice.value)}</b>? This resumes the remaining checks.</p><button onclick='sendAnswer(${Number(r.version)})'>Confirm decision</button> <button onclick='chooseAnswer(null)'>Back</button>`;
 return r.choices.map((c,i)=>`<button onclick='chooseAnswer(${i})'>${esc(c)}</button>`).join(' ');
}
function openBrief(id){briefChoice=null;briefId=id;haptic('light');render(true);document.querySelector('.scroll').scrollTop=0}
function filterBrief(f){briefFilter=f;render(true)}
function outcomeBrief(rows){
 const labels={decision:'Needs you',queued:'Queued',running:'Working',failed:'Check failed',uncertain:'Check worker',review:'Draft ready',planned:'Proposed',stopped:'Stopped',resolved:'Already passing',revoked:'Revoked',stale:'Earlier revision',expired:'Time expired',paused:'Paused'};
 const names={baseline:'Reproduce the failure',control:'Check the control',draft:'Prepare patch',verify:'Verify patch',review:'Review scope'};
 const attention=r=>['decision','failed','uncertain','stale'].includes(r.state);
 const ready=r=>r.state==='review';
 const label=r=>labels[r.state]||r.state;
 const time=r=>new Date(r.time).toLocaleString(undefined,{month:'short',day:'numeric',hour:'numeric',minute:'2-digit'});
 const cap=r=>`<div class='caption'><small>${esc(r.project)} · ${esc(r.head.slice(0,7))}</small><span class='status'>${esc(label(r))}</span></div>`;
 const steps=r=>`<div class='steps' aria-hidden='true'>${r.tasks.map(t=>`<i class='${esc(t.state)}'></i>`).join('')}</div>`;
 const row=rows.find(r=>r.id===briefId);
 if(row)return `<div class='brief'><button onclick='openBrief(null)'>← All tasks</button><p>${esc(time(row))} · Last recorded</p>${cap(row)}<h2>${esc(row.goal)}</h2>
 ${row.state==='decision'&&row.question?`<div class='choice'><b>${esc(row.question)}</b>${promptAnswer(row)}</div>`:''}
 ${row.answer?`<p>Decision · ${esc(row.answer)}</p>`:''}${steps(row)}
 ${row.tasks.map(t=>`<div class='caption step'><b>${esc(names[t.name]||t.name)}</b><span>${esc(t.state)}${Number.isInteger(t.exit)?' · exit '+t.exit:''}</span></div>`).join('')}
 <p>Draft only · Verify the current revision in Prism before using this result.</p>
 <button onclick='copyText(&#39;stellar outcome show ${row.id}&#39;,&#39;Copied inspection command&#39;)'>Copy desktop command</button></div>`;
 const count=rows.filter(attention).length;
 const filtered=rows.filter(r=>briefFilter==='All'||(briefFilter==='Review'?ready(r):attention(r)));
 return `<div class='brief'><small>PROJECTS · LAST REPORTED</small><h2>${count?count+(count===1?' needs attention':' need attention'):'Your project work'}</h2>
 <p>${rows.length?rows.filter(ready).length+(rows.filter(ready).length===1?' draft':' drafts')+' for review · '+rows.filter(r=>r.state==='running').length+' running':'Enable mobile summaries on a project in your personal init. Terminal output and source files stay on your workstation.'}</p>
 <div class='filters'>${['All','Attention','Review'].map(f=>`<button aria-pressed='${briefFilter===f}' onclick='filterBrief(&#39;${f}&#39;)'>${f}</button>`).join('')}</div>
 ${filtered.sort((a,b)=>attention(b)-attention(a)).map(r=>`<button class='outcome' onclick='openBrief(&#39;${r.id}&#39;)'>${cap(r)}<strong>${esc(r.goal)}</strong>${steps(r)}<div class='caption'><small>${r.tasks.filter(t=>t.state==='done').length} of ${r.tasks.length} checks</small><small>${esc(time(r))} →</small></div></button>`).join('')||'<p>No tasks in this view.</p>'}</div>`;
}
function stateSig(){
  try{
    return activeTab+'|'+inboxFilter+'|'+JSON.stringify({
      t:(state.triage||[]).map(x=>[x.host,x.pane_id,x.tab_name,x.project,x.harness,x.project_order,x.rail_status,x.park_note,x.state,x.bucket,x.summary,x.fg_proc,x.approval,x.preview,x.frozen,x.chips,x.unread,x.watchdog_reason]),
      n:(state.notifications||[]).map(x=>x.id),
      m:threadsCache.map(t=>[t.id,t.msgs.length,t.latest]),
      o:state.outcomes,p:state.projects,
      w:(state.work_cards||[]).map(c=>[c.id,c.body])
    });
  }catch(_){return String(Date.now());}
}

function render(force){
  updateTabBadges();
  if(document.getElementById('peersBackdrop')&&document.getElementById('peersBackdrop').classList.contains('open'))renderPeersSheet();
  const titleMap={today:'Today',triage:'Sessions',inbox:'Inbox',projects:'Projects'};
  document.getElementById('pageTitle').textContent=titleMap[activeTab]||'Now';
  document.getElementById('sessKicker').textContent=(state.session||'loom-mux').toUpperCase();
  renderVtPromptBar();

  const sig=stateSig();
  if(!force&&sig===lastRenderSig)return;
  lastRenderSig=sig;

  document.getElementById('nowBar').hidden=activeTab!=='triage';
  const el=document.getElementById('mainView');
  const prevRail=el.querySelector('.rail');
  const prevRailLeft=prevRail?prevRail.scrollLeft:0;

  if(activeTab==='today'){
    el.innerHTML=outcomeBrief((state.outcomes||[]).filter(r=>/^[0-9a-f]{16}$/.test(r.id)));return;
  }
  if(activeTab==='triage'){
    syncNowBar();
    const browsing=!nowQuery.trim()&&nowMode!=='parked';
    const archived=(state.triage||[]).filter(x=>x.bucket==='archived'&&(x.host||'local')==='local');
    let html='';
    const notifs=browsing?(state.notifications||[]):[];
    if(notifs.length){
      html+=`<div class='status-bar attention'><span style='display:inline-flex;align-items:center;gap:6px'>${ico('bell',14)} ${notifs.length} pending approval${notifs.length>1?'s':''}</span><span class='mono' style='font-size:11px'>HARNESS</span></div>`;
      html+=`<div class='sec-lbl'>Actionable Notifications</div>`;
      html+=notifs.map(n=>{
        const isGrant=n.kind==='grant-request';
        const curP=(window._notifPreset&&window._notifPreset[n.id])||n.preset||'full';
        const curS=(window._notifScope&&window._notifScope[n.id]!==undefined)?window._notifScope[n.id]:(n.scope||'');
        const presets=[['view','View'],['pair','Pair'],['full','Full + REPL']];
        return `<div class='hero-card' style='cursor:default'>
          <div class='row-top'>
            <div style='display:flex;align-items:center;gap:8px;min-width:0'>
              <div class='avatar task'>${isGrant?ico('users',16):ico('link',16)}</div>
              <div style='min-width:0'>
                <div class='row-title'>${esc(n.title||'Action Request')}</div>
                <div class='row-meta mono'><span>@${esc(n.from||'teammate')}</span><span>·</span><span>${esc(isGrant?'ACCESS REQUEST':'PEER INVITE')}</span></div>
              </div>
            </div>
          </div>
          <div class='row-sub' style='margin:4px 0 6px;font-size:12.5px;white-space:normal'>${esc(n.summary||'')}</div>`+
          (isGrant
            ? `<div style='display:flex;gap:6px;flex-wrap:wrap;margin-bottom:6px'>`+
                presets.map(([k,lbl])=>`<button class='chip ${curP===k?'active':''}' onclick=\"setNotifPreset('${esc(n.id)}','${k}')\">${lbl}</button>`).join('')+
              `</div>
              <input class='field' style='margin-bottom:6px;height:36px;font-size:12px' value='${esc(curS)}' placeholder='Scope (e.g. Ora-C, or empty for All)' oninput=\"setNotifScope('${esc(n.id)}',this.value)\">`
            : '')+
          `<div style='display:flex;gap:8px'>
            <button class='btn accent' style='flex:1' onclick=\"approveNotif('${esc(n.id)}')\">${ico('check',15)} ${esc(n.approve_label||'Approve')}</button>
            <button class='btn' onclick=\"dismissNotif('${esc(n.id)}')\">${ico('x',15)} ${esc(n.decline_label||'Decline')}</button>
          </div>
        </div>`;
      }).join('');
    }
    const renderAttention=it=>{
        const opts=it.approval?.options||[];
        return `<div class='hero-card' onclick=\"openVt('${attrArg(it.pane_id)}','${attrArg(it.host||'local')}','${attrArg(it.tab_name)}',false,'${attrArg(it.harness||'shell')}')\">
          <div class='row-top'>
            <div style='display:flex;align-items:center;gap:8px;min-width:0'>
              <div class='squircle ${esc(it.harness||'shell')}'>${harnessCode(it.harness)}<span class='badge-dot led warn'></span></div>
              <div style='min-width:0'>
                <div class='row-title'>${esc(it.tab_name)}</div>
                <div class='row-meta mono'><span>${it.host&&it.host!=='local'?esc(it.host)+' · ':''}${esc(it.project||'local')}</span>${it.yolo?`<span class='micro yolo'>YOLO</span>`:''}</div>
              </div>
            </div>
            <span class='micro blocked'>${it.watchdog_reason==='stuck'?'Stuck':'Needs you'}</span>
          </div>
          ${it.summary?`<div style='font-size:13px;font-weight:600;color:var(--ink)'>${esc(it.summary)}</div>`:''}
          <div class='hero-quote mono'>${esc((it.approval&&it.approval.detail)||it.preview||'Open the terminal for details.')}</div>
          ${(it.chips&&it.chips.length)?`<div style='display:flex;flex-wrap:wrap;gap:6px' onclick='event.stopPropagation()'>`+it.chips.map(c=>`<button class='tool-pill' style='height:30px;font-size:12px' onclick=\"actPane('${attrArg(it.pane_id)}','${attrArg(it.host||'local')}','${attrArg(c)}\\r','Sent: ${attrArg(c)}')\">${esc(c)}</button>`).join('')+`</div>`:''}
          <div style='display:flex;gap:6px;flex-wrap:wrap' onclick='event.stopPropagation()'>`+
            (!opts.length?`<button class='btn accent' style='flex:1' onclick=\"this.closest('.hero-card').click()\">Review</button>`:'')+
            opts.map(o=>`<button class='btn ${o.style==='approve'?'approve':o.style==='reject'?'reject':''}' style='flex:1' onclick=\"actPane('${attrArg(it.pane_id)}','${attrArg(it.host||'local')}','${attrArg(o.keys)}','${attrArg(o.label)}')\">${esc(o.label)}</button>`).join('')+
            (it.host&&it.host!=='local'?'':`<button class='icon-btn' style='height:40px;width:40px' onclick=\"setBucket('${attrArg(it.tab_id)}','parked')\" title='Park'>${ico('pause',15)}</button>
            <button class='icon-btn' style='height:40px;width:40px' onclick=\"setBucket('${attrArg(it.tab_id)}','archived')\" title='Archive'>${ico('archive',15)}</button>`)+`
          </div>
        </div>`;
    };
    const wcards=browsing?(state.work_cards||[]):[];
    if(wcards.length){
      html+=`<div class='sec-lbl'><span>Work Cards · init.ec</span><span class='mono'>${wcards.length}</span></div><div class='group'>`+
        wcards.map(wc=>`<div class='row' style='cursor:default'><div class='row-body'><div class='row-top'><span class='row-title'>${esc(wc.title||wc.id)}</span></div><div class='row-sub mono' style='white-space:pre-wrap;font-size:12px'>${esc(wc.body||'')}</div></div></div>`).join('')+`</div>`;
    }
    const syncSessById=new Map((tailnetSync.sessions||[]).map(s=>[String(s.id||''),s]));
    const syncThreadById=new Map((tailnetSync.threads||[]).map(t=>[String(t.id||''),t]));
    const renderGlassSessionCard=it=>{
      const remote=it.host&&it.host!=='local';
      const ss=remote?{}:syncSessById.get(String(it.pane_id||''))||{};
      const isUnread=Boolean(ss['unread?']||it.unread);
      const isFrozen=Boolean(ss['frozen?']||it.frozen||it.state==='frozen');
      const isWorking=(it.state==='working'||ss.status==='working');
      const qas=Array.isArray(ss['quick-actions'])&&ss['quick-actions'].length?ss['quick-actions']:[
        ...(isFrozen?[{label:'Thaw',op:'session/thaw',style:'accent'}]:[]),
        ...(isWorking?[{label:'Stop',op:'session/interrupt',style:'danger'}]:[]),
        ...(isUnread?[{label:'Mark Read',op:'session/mark-read',style:'ghost'}]:[]),
        {label:'Park',op:'session/park',style:'ghost'}
      ];
      const actBtns=remote?'':qas.filter(a=>['session/thaw','session/interrupt','session/mark-read','session/park'].includes(a.op)).map(a=>`<button class='glass-act ${esc(a.style||'')}' onclick=\"event.stopPropagation();runSessionQuickAction('${attrArg(it.pane_id)}','${attrArg(it.tab_id)}','${attrArg(it.host||'local')}','${esc(a.op)}','${attrArg(a.keys||'')}','${esc(a.label)}')\">${esc(a.label)}</button>`).join('');
      const parked=it.bucket==='parked';
      const key=sessionKey(it),expanded=key===openActions;
      const label=parked?'Parked':isFrozen?'Frozen':it.state==='idle'&&it.harness==='shell'?'Idle':stateLabel(it);
      const project=nowMode!=='project'||nowQuery.trim()?it.project:'';
      const summary=it.park_note||it.summary||ss.detail||lastLine(it.preview);
      const meta=[remote?it.host:'',project,it.yolo?'YOLO':'',summary].filter(Boolean).join(' · ');
      const archive=`<button class='glass-act' onclick=\"setBucket('${attrArg(it.tab_id)}','archived')\">Archive</button>`;
      const resume=`<button class='glass-act accent' onclick=\"setBucket('${attrArg(it.tab_id)}','active')\">Resume</button>`;
      return `<div class='rail-entry ${parked?'parked':''}'>
        <div class='session-card'>
          <button class='session-open' onclick=\"openVt('${attrArg(it.pane_id)}','${attrArg(it.host||'local')}','${attrArg(it.tab_name)}',false,'${attrArg(it.harness||'shell')}')\">
            <span class='squircle ${esc(it.harness||'shell')}'>${harnessCode(it.harness)}<span class='badge-dot led ${parked?'idle':ledCls(it.state)}'></span></span>
            <span class='glass-title-wrap'>
              <span class='row-title'>${isUnread?\"<span class='unread-dot' title='Unread'></span> \":''}${esc(it.tab_name||'Session')}</span>
              <span class='session-info'>${esc(meta)}</span>
            </span>
            <span class='micro ${parked?'':esc(stateCls(it))}'>${esc(label)}</span>
          </button>
          ${remote?'':`<button class='session-tools' aria-label='Actions for ${esc(it.tab_name)}' aria-expanded='${expanded}' onclick=\"toggleSessionActions('${attrArg(key)}')\">•••</button>`}
        </div>
        ${expanded&&!remote?`<div class='glass-actions'>${parked?resume:actBtns}${archive}</div>`:''}
      </div>`;
    };
    const renderGlassThreadCard=(t,idx)=>{
      const st=syncThreadById.get(String(t.id||''))||{};
      const isUnread=(st['unread?']!==undefined)?Boolean(st['unread?']):true;
      const isBlocked=Boolean(st['blocked?']||(t.kind==='task'&&!st['claimed?']));
      const isClaimed=Boolean(st['claimed?']);
      const latest=(t.msgs&&t.msgs.length)?t.msgs[t.msgs.length-1]:{};
      const latestId=st['latest-msg-id']||latest.id||t.id;
      const cardCls='glass-card thread-card'+(isBlocked?' is-blocked':isUnread?' is-unread':'');
      const replyOpen=(openReplyThreadId===t.id);
      return `<div class='${cardCls}' onclick='openThread(${idx})'>
        <div class='glass-top'>
          <div class='glass-head'>
            <div class='avatar ${t.kind==='task'?'task':''}'>${esc(initials(t.lastSender))}</div>
            <div class='glass-title-wrap'>
              <div class='row-title'>${isUnread?`<span class='unread-dot' style='margin-right:6px'></span>`:''}${esc(t.title)}</div>
              <div class='row-meta mono'><span>@${esc(t.lastSender)}</span><span>· ${esc(topTopic(t.topic))}</span><span>· ${relTime(t.latest)}</span></div>
            </div>
          </div>
          <div class='glass-badges'>
            ${isBlocked?`<span class='micro blocked'>ACTION</span>`:''}
            ${isClaimed?`<span class='micro done'>CLAIMED</span>`:''}
            ${t.msgs.length>1?`<span class='cnt-pill mono'>${t.msgs.length}</span>`:''}
          </div>
        </div>
        <div class='glass-body'>${esc(cleanSnippet(t.lastBody).slice(0,150))}</div>
        <div class='glass-actions' onclick='event.stopPropagation()'>
          <button class='glass-act accent' onclick=\"toggleCardReply('${esc(t.id)}')\">${ico('send',12)} Reply</button>
          <details class='thread-options'><summary class='glass-act'>More ${ico('chevron-down',14)}</summary>
          <div class='glass-actions'>
          <button class='glass-act' onclick=\"tailnetAct({op:'thread/dispatch','thread-id':'${esc(t.id)}','msg-id':'${esc(latestId)}',title:'${attrArg(t.title)}',topic:'${attrArg(t.topic)}',sender:'${attrArg(t.lastSender)}',body:'${attrArg(t.lastBody)}'},'Dispatched to agent')\">${ico('zap',12)} Run Agent</button>
          ${t.kind==='task'&&!isClaimed?`<button class='glass-act' onclick=\"tailnetAct({op:'thread/claim','thread-id':'${esc(t.id)}','msg-id':'${esc(latestId)}'},'Claimed')\">Claim</button>`:''}
          ${isUnread?`<button class='glass-act' onclick=\"tailnetAct({op:'thread/mark-read','thread-id':'${esc(t.id)}','msg-id':'${esc(latestId)}'},'Marked read')\">Read</button>`:''}
          <button class='glass-act approve' onclick=\"tailnetAct({op:'thread/done','thread-id':'${esc(t.id)}','msg-id':'${esc(latestId)}'},'Done')\">${ico('check',12)} Done</button>
          </div></details>
        </div>
        ${replyOpen?`<div class='glass-reply-row' onclick='event.stopPropagation()'><textarea class='glass-reply-in' id='reply-in-${esc(t.id)}' placeholder='Write a reply…' aria-label='Reply' enterkeyhint='enter' rows='1' oninput='autoGrow(this)'></textarea><button class='glass-act accent' onclick=\"submitCardReply('${esc(t.id)}','${esc(latestId)}','${attrArg(t.topic)}','${attrArg(t.title)}')\">Send</button></div>`:''}
      </div>`;
    };
    html+=nowGroups.map((group,index)=>{
      const expanded=!foldedGroups.has(group.key);
      const totals=new Map();
      for(const item of group.items){
        const status=railStatus(item);
        totals.set(status,(totals.get(status)||0)+1);
      }
      const counts=[['needs-you','warn','need input'],['running','info','running'],['idle','idle','idle'],['parked','frozen','parked']]
        .filter(([status])=>totals.has(status))
        .map(([status,cls,label])=>`<span class='mono' aria-label='${totals.get(status)} ${label}'><span class='led ${cls}'></span>${totals.get(status)}</span>`).join('');
      const rows=expanded?group.items.map(it=>railStatus(it)==='needs-you'?renderAttention(it):renderGlassSessionCard(it)).join(''):'';
      return `<section class='rail-group'>
        <button class='group-toggle' aria-expanded='${expanded}' onclick='foldNow(${index})'>
          ${ico(expanded?'chevron-down':'chevron-right',15)}
          <span class='group-name'>${esc(group.title)}</span>${counts}
        </button>
        ${expanded?`<div class='rail-body'>${rows}</div>`:''}
      </section>`;
    }).join('');
    if(!nowGroups.length){
      html+=`<div class='empty'>${nowQuery.trim()?'No matching sessions':nowMode==='parked'?'No parked sessions':'No active sessions'}</div>`;
    }
    if(!nowQuery.trim()&&nowMode!=='parked'&&threadsCache.length){
      const topIn=threadsCache.slice(0,4);
      html+=`<div class='sec-lbl'><span>Inbox</span><span class='mono' onclick=\"setTab('inbox')\" style='cursor:pointer;display:inline-flex;align-items:center;gap:2px'>See all (${threadsCache.length}) ${ico('chevron-right',13)}</span></div><div class='glass-stack'>`+
        topIn.map(t=>renderGlassThreadCard(t,threadsCache.indexOf(t))).join('')+`</div>`;
    }
    if(archived.length&&!nowQuery.trim()&&nowMode==='parked'){
      html+=`<div class='sec-lbl'><span>Archived</span><span class='mono'>${archived.length}</span></div><div class='group'>`+
        archived.map(it=>`<div class='row' style='opacity:0.72'><div class='row-body'><div class='row-top'><span class='row-title'>${esc(it.tab_name)}</span><button class='tool-pill' style='height:30px;padding:0 10px' onclick=\"setBucket('${attrArg(it.tab_id)}','active')\">Restore</button></div></div></div>`).join('')+`</div>`;
    }
    el.innerHTML=html;
    bindSwipeRows(el);

  }else if(activeTab==='inbox'){
    const counts={};
    threadsCache.forEach(t=>{const k=topTopic(t.topic);counts[k]=(counts[k]||0)+1;});
    const topics=Object.keys(counts).sort((a,b)=>counts[b]-counts[a]).slice(0,8);
    let html=`<div class='rail'>`+
      `<span class='chip ${inboxFilter==='all'?'active':''}' onclick=\"setInboxFilter('all')\">All (${threadsCache.length})</span>`+
      `<span class='chip ${inboxFilter==='tasks'?'active':''}' onclick=\"setInboxFilter('tasks')\">Tasks</span>`+
      topics.map(tp=>`<span class='chip ${inboxFilter===tp?'active':''}' onclick=\"setInboxFilter('${esc(tp)}')\">${esc(tp)}</span>`).join('')+
      `<span class='chip' onclick=\"apiPost({op:'refresh-inbox'}).then(()=>{haptic('light');toast('Synced');refresh(true);})\">${ico('refresh',13)} Sync</span></div>`;
    const vis=threadsCache.filter(t=>inboxFilter==='all'?true:inboxFilter==='tasks'?t.kind==='task':topTopic(t.topic)===inboxFilter);
    const tasks=vis.filter(t=>t.kind==='task');
    const msgs=vis.filter(t=>t.kind!=='task');
    const syncThreadById=new Map((tailnetSync.threads||[]).map(t=>[String(t.id||''),t]));
    const renderThreadCard=t=>{
      const idx=threadsCache.indexOf(t);
      const st=syncThreadById.get(String(t.id||''))||{};
      const isUnread=(st['unread?']!==undefined)?Boolean(st['unread?']):true;
      const isBlocked=Boolean(st['blocked?']||(t.kind==='task'&&!st['claimed?']));
      const isClaimed=Boolean(st['claimed?']);
      const latest=(t.msgs&&t.msgs.length)?t.msgs[t.msgs.length-1]:{};
      const latestId=st['latest-msg-id']||latest.id||t.id;
      const cardCls='glass-card thread-card'+(isBlocked?' is-blocked':isUnread?' is-unread':'');
      const replyOpen=(openReplyThreadId===t.id);
      return `<div class='${cardCls}' onclick='openThread(${idx})'>
        <div class='glass-top'>
          <div class='glass-head'>
            <div class='avatar ${t.kind==='task'?'task':''}'>${esc(initials(t.lastSender))}</div>
            <div class='glass-title-wrap'>
              <div class='row-title'>${isUnread?`<span class='unread-dot' style='margin-right:6px'></span>`:''}${esc(t.title)}</div>
              <div class='row-meta mono'><span>@${esc(t.lastSender)}</span><span>· ${esc(topTopic(t.topic))}</span><span>· ${relTime(t.latest)}</span></div>
            </div>
          </div>
          <div class='glass-badges'>
            ${isBlocked?`<span class='micro blocked'>ACTION</span>`:''}
            ${isClaimed?`<span class='micro done'>CLAIMED</span>`:''}
            ${t.msgs.length>1?`<span class='cnt-pill mono'>${t.msgs.length}</span>`:''}
          </div>
        </div>
        <div class='glass-body'>${esc(cleanSnippet(t.lastBody).slice(0,160))}</div>
        <div class='glass-actions' onclick='event.stopPropagation()'>
          <button class='glass-act accent' onclick=\"toggleCardReply('${esc(t.id)}')\">${ico('send',12)} Reply</button>
          <details class='thread-options'><summary class='glass-act'>More ${ico('chevron-down',14)}</summary>
          <div class='glass-actions'>
          <button class='glass-act' onclick=\"tailnetAct({op:'thread/dispatch','thread-id':'${esc(t.id)}','msg-id':'${esc(latestId)}',title:'${attrArg(t.title)}',topic:'${attrArg(t.topic)}',sender:'${attrArg(t.lastSender)}',body:'${attrArg(t.lastBody)}'},'Dispatched to agent')\">${ico('zap',12)} Run Agent</button>
          ${t.kind==='task'&&!isClaimed?`<button class='glass-act' onclick=\"tailnetAct({op:'thread/claim','thread-id':'${esc(t.id)}','msg-id':'${esc(latestId)}'},'Claimed')\">Claim</button>`:''}
          ${isUnread?`<button class='glass-act' onclick=\"tailnetAct({op:'thread/mark-read','thread-id':'${esc(t.id)}','msg-id':'${esc(latestId)}'},'Marked read')\">Read</button>`:''}
          <button class='glass-act approve' onclick=\"tailnetAct({op:'thread/done','thread-id':'${esc(t.id)}','msg-id':'${esc(latestId)}'},'Done')\">${ico('check',12)} Done</button>
          <button class='glass-act' aria-label='Archive' onclick=\"tailnetAct({op:'thread/archive','thread-id':'${esc(t.id)}','msg-id':'${esc(latestId)}'},'Archived')\">${ico('archive',12)}</button>
          </div></details>
        </div>
        ${replyOpen?`<div class='glass-reply-row' onclick='event.stopPropagation()'><textarea class='glass-reply-in' id='reply-in-${esc(t.id)}' placeholder='Write a reply…' aria-label='Reply' enterkeyhint='enter' rows='1' oninput='autoGrow(this)'></textarea><button class='glass-act accent' onclick=\"submitCardReply('${esc(t.id)}','${esc(latestId)}','${attrArg(t.topic)}','${attrArg(t.title)}')\">Send</button></div>`:''}
      </div>`;
    };
    if(!vis.length)html+=`<div class='empty'>No threads in this filter.</div>`;
    else{
      if(tasks.length)html+=`<div class='sec-lbl'><span>Tasks</span><span class='mono'>${tasks.length}</span></div><div class='glass-stack'>${tasks.map(renderThreadCard).join('')}</div>`;
      if(msgs.length)html+=`<div class='sec-lbl'><span>Messages</span><span class='mono'>${msgs.length}</span></div><div class='glass-stack'>${msgs.map(renderThreadCard).join('')}</div>`;
    }
    el.innerHTML=html;
    const newRail=el.querySelector('.rail');
    if(newRail&&prevRailLeft)newRail.scrollLeft=prevRailLeft;
    bindSwipeRows(el);
  }else if(activeTab==='projects'){
    const projs=state.projects||[];
    const runningByProj={};
    (state.triage||[]).forEach(t=>{if(t.project)runningByProj[t.project]=(runningByProj[t.project]||0)+1;});
    const activeP=projs.filter(p=>runningByProj[p.name]);
    const otherP=projs.filter(p=>!runningByProj[p.name]);
    const renderProjRow=p=>{
      const cnt=runningByProj[p.name]||0;
      return `<div class='row' onclick=\"openNewSession('${esc(p.path)}','${esc(p.name)}')\">
        <div class='squircle ${cnt?'agy':'shell'}'>${esc(initials(p.name))}${cnt?`<span class='badge-dot led'></span>`:''}</div>
        <div class='row-body'>
          <div class='row-title'>${esc(p.name)}</div>
          <div class='row-meta mono'>${p.category?`<span>${esc(p.category)}</span>`:''}${p.branch?`<span>· ${esc(p.branch)}</span>`:''}${cnt?`<span>· ${cnt} live</span>`:''}</div>
        </div>
        <span class='chev'>${ico('plus',16)}</span>
      </div>`;
    };
    let html='';
    if(activeP.length)html+=`<div class='sec-lbl'><span>Active Now</span><span class='mono'>${activeP.length}</span></div><div class='group'>${activeP.map(renderProjRow).join('')}</div>`;
    html+=`<div class='sec-lbl'><span>All Projects</span><span class='mono'>${otherP.length}</span></div><div class='group'>${otherP.map(renderProjRow).join('')}</div>`;
    el.innerHTML=html;
  }
}

function attrArg(s){return esc(escJsStr(s));}
function escJsStr(s){return String(s||'').replace(/\\\\/g,'\\\\\\\\').replace(/'/g,\"\\\\'\").replace(/\\r/g,'\\\\r').replace(/\\n/g,'\\\\n').replace(/\\x1b/g,'\\\\x1b');}

// ── Swipe-Left Row Actions & Swipe-Down Sheet Dismiss ────────────────────────
let openSwipeRow=null;
function bindSwipeRows(root){
  root.querySelectorAll('.swipe-row').forEach(row=>{
    let sx=0,sy=0,dx=0,dragging=false,locked=false;
    const maxOpen=row.parentElement.querySelectorAll('.swipe-act').length*68;
    row.addEventListener('touchstart',e=>{
      if(e.touches.length!==1)return;
      if(openSwipeRow&&openSwipeRow!==row){openSwipeRow.style.transform='';openSwipeRow=null;}
      sx=e.touches[0].clientX;sy=e.touches[0].clientY;dx=0;dragging=false;locked=false;
      row.style.transition='none';
    },{passive:true});
    row.addEventListener('touchmove',e=>{
      if(locked||e.touches.length!==1)return;
      const mx=e.touches[0].clientX-sx,my=e.touches[0].clientY-sy;
      if(!dragging){
        if(Math.abs(my)>Math.abs(mx)&&Math.abs(my)>8){locked=true;return;}
        if(mx<-10)dragging=true;
      }
      if(dragging){dx=Math.max(-maxOpen,Math.min(0,mx));row.style.transform=`translateX(${dx}px)`;}
    },{passive:true});
    row.addEventListener('touchend',()=>{
      row.style.transition='';
      if(dragging){
        if(dx<-48){row.style.transform=`translateX(-${maxOpen}px)`;openSwipeRow=row;haptic('light');}
        else{row.style.transform='';if(openSwipeRow===row)openSwipeRow=null;}
        setTimeout(()=>{dragging=false;},60);
      }
    });
  });
}

(function bindSheetDismiss(){
  document.querySelectorAll('[data-dismiss]').forEach(hit=>{
    const id=hit.dataset.dismiss;
    const sheet=hit.closest('.sheet');
    if(!sheet)return;
    let sy=0,dy=0;
    hit.addEventListener('touchstart',e=>{if(e.touches.length===1){sy=e.touches[0].clientY;dy=0;sheet.style.transition='none';}},{passive:true});
    hit.addEventListener('touchmove',e=>{if(e.touches.length===1){dy=Math.max(0,e.touches[0].clientY-sy);sheet.style.transform=`translateY(${dy}px)`; }},{passive:true});
    hit.addEventListener('touchend',()=>{
      sheet.style.transition='';sheet.style.transform='';
      if(dy>90){haptic('light');closeSheet(id);}
    });
  });
})();

function setInboxFilter(f){haptic('light');inboxFilter=f;render(true);}
const threadDrafts=new Map();
function openThread(idx){
  if(idx<0||idx>=threadsCache.length)return;
  haptic('light');
  openThreadIdx=idx;
  const t=threadsCache[idx];
  const reply=document.getElementById('threadReplyIn');
  if(reply.dataset.thread)threadDrafts.set(reply.dataset.thread,reply.value);
  reply.dataset.thread=t.id;
  reply.value=threadDrafts.get(String(t.id))||'';
  autoGrow(reply);
  document.getElementById('msgTitle').textContent=t.title;
  document.getElementById('msgMeta').textContent=`${t.topic} · ${t.msgs.length} message${t.msgs.length>1?'s':''}`;
  document.getElementById('msgThreadBody').innerHTML=t.msgs.map(m=>`
    <div class='msg-entry'>
      <div class='msg-entry-hdr'><span>${esc(m.sender)} → ${esc((m.recipients||[]).join(', '))}</span><span class='mono'>${relTime(m.created)}</span></div>
      <div class='msg-entry-body'>${esc(m.body||'(empty)')}</div>
    </div>`).join('');
  document.getElementById('msgBackdrop').classList.add('open');
}
function stepThread(delta){
  const next=openThreadIdx+delta;
  if(next>=0&&next<threadsCache.length)openThread(next);
}
async function summarizeOpenThread(){
  const t=threadsCache[openThreadIdx];if(!t)return;
  haptic('light');
  const bodyEl=document.getElementById('msgThreadBody');if(!bodyEl)return;
  const old=document.getElementById('threadSummaryBox');if(old)old.remove();
  const box=document.createElement('div');
  box.id='threadSummaryBox';box.className='hero-quote';box.style.maxHeight='none';box.textContent='Summarizing thread...';
  bodyEl.insertBefore(box,bodyEl.firstChild);
  const fullBody=(t.msgs||[]).map(m=>(m.sender||'')+': '+(m.body||'')).join('\\n\\n');
  const r=await apiPost({op:'summarize-thread',title:t.title,topic:t.topic,body:fullBody});
  if(r&&r.ok){
    box.innerHTML=`<div style='font-weight:700;margin-bottom:4px'>${esc(r.brief||'')}</div><div class='mono' style='font-size:11px;color:var(--ink-2)'>Project: ${esc(r.project||'auto')} · Draft: ${esc(r.draft_prompt||'')}</div>`;
  }else{box.textContent='Summary unavailable: '+(r&&r.error||'error');}
}
async function dispatchOpenThread(){
  const t=threadsCache[openThreadIdx];if(!t)return;
  haptic('approve');
  await apiPost({op:'dispatch-msg',id:t.id,title:t.title,topic:t.topic,yolo:false});
  closeSheet('msgBackdrop');toast('Dispatched to Claude (YOLO)');setTab('triage');setTimeout(()=>refresh(true),250);
}

function openNewSession(prefillPath){
  haptic('light');
  const sel=document.getElementById('nsProject');
  const pathIn=document.getElementById('nsPath');
  const projs=state.projects||[];
  sel.innerHTML=`<option value=''>— Custom / New folder above —</option>`+projs.map(p=>`<option value='${esc(p.path)}' data-name='${esc(p.name)}'>${esc(p.label||p.name)}${p.branch?' ('+esc(p.branch)+')':''}</option>`).join('');
  const initPath=prefillPath||state.focused_cwd||'';
  if(initPath){sel.value=initPath;if(pathIn)pathIn.value=initPath;}
  else{sel.value='';if(pathIn)pathIn.value='~/code/products/';}
  document.getElementById('nsName').value='';
  yoloOn=false;document.getElementById('yoloSwitch').classList.remove('on');
  pickHarness('claude');
  document.getElementById('newSessBackdrop').classList.add('open');
}
function onPickProject(){const sel=document.getElementById('nsProject');if(sel.value)document.getElementById('nsPath').value=sel.value;}
function setFolderBase(base){const el=document.getElementById('nsPath');el.value=base;el.focus();document.getElementById('nsProject').value='';}
function toggleYolo(){haptic('light');yoloOn=!yoloOn;document.getElementById('yoloSwitch').classList.toggle('on',yoloOn);}
function pickHarness(h){haptic('light');selHarness=h;document.querySelectorAll('.h-pick').forEach(b=>b.classList.toggle('selected',b.dataset.h===h));}
async function launchNewSession(){
  const pathIn=document.getElementById('nsPath'),sel=document.getElementById('nsProject'),opt=sel.options[sel.selectedIndex];
  const cwd=(pathIn.value||'').trim()||sel.value||'';
  const baseNm=cwd.replace(/[/]+$/,'').split('/').pop()||'workspace';
  const projName=(cwd===sel.value&&opt&&opt.dataset&&opt.dataset.name)||baseNm;
  const customName=document.getElementById('nsName').value.trim();
  haptic('approve');
  const r=await apiPost({op:'spawn-project',name:customName||projName,path:cwd,harness:selHarness,yolo:yoloOn});
  closeSheet('newSessBackdrop');
  if(r&&r.ok){toast('Launched '+selHarness+' in '+baseNm);setTab('triage');setTimeout(()=>refresh(true),250);}
  else toast('Error: '+(r&&r.error||'failed'));
}

function openOmni(){haptic('light');document.getElementById('omniBackdrop').classList.add('open');const i=document.getElementById('omniIn');i.value='';i.focus();onOmniInput();}
function setOmni(v){document.getElementById('omniIn').value=v;runOmni();}
function onOmniInput(){
  const q=document.getElementById('omniIn').value.trim();
  const out=document.getElementById('omniResults');
  if(!q){out.innerHTML=`<div style='font-size:12px;color:var(--ink-3)' class='mono'>Search sessions, threads, projects · (expr) for REPL · /pat for grep</div>`;return;}
  if(q.startsWith('(')||q.startsWith('/')||q.startsWith('+peer')||q.startsWith('@')){out.innerHTML=`<div style='font-size:12px;color:var(--ink-3)' class='mono'>Press Run to execute ${esc(q)}</div>`;return;}
  const ql=q.toLowerCase();const rows=[];
  (state.triage||[]).filter(t=>(t.tab_name+' '+t.project+' '+t.preview).toLowerCase().includes(ql)).slice(0,4).forEach(t=>{
    rows.push(`<div class='row' onclick=\"closeSheet('omniBackdrop');openVt('${attrArg(t.pane_id)}','${attrArg(t.host||'local')}','${attrArg(t.tab_name)}',false,'${attrArg(t.harness||'shell')}')\"><div class='squircle ${esc(t.harness||'shell')}'>${harnessCode(t.harness)}</div><div class='row-body'><div class='row-title'>${esc(t.tab_name)}</div><div class='row-sub'>${esc(t.summary||lastLine(t.preview))}</div></div><span class='chev'>${ico('chevron-right',15)}</span></div>`);
  });
  threadsCache.filter(t=>(t.title+' '+t.topic+' '+t.lastSender).toLowerCase().includes(ql)).slice(0,4).forEach(t=>{
    const idx=threadsCache.indexOf(t);
    rows.push(`<div class='row' onclick=\"closeSheet('omniBackdrop');openThread(${idx})\"><div class='avatar'>${esc(initials(t.lastSender))}</div><div class='row-body'><div class='row-title'>${esc(t.title)}</div><div class='row-sub'>${esc(t.lastSender)} · ${esc(t.topic)}</div></div><span class='chev'>${ico('chevron-right',15)}</span></div>`);
  });
  out.innerHTML=rows.length?`<div class='group'>${rows.join('')}</div>`:`<div class='empty' style='padding:24px'>No matches for \"${esc(q)}\"</div>`;
}
async function runOmni(){
  const q=document.getElementById('omniIn').value.trim();
  const out=document.getElementById('omniResults');if(!q)return;
  haptic('light');
  if(q.startsWith('@')){
    out.innerHTML=`<div class='hero-quote mono'>Prism thinking...</div>`;
    const r=await apiPost({op:'copilot-turn',task:q.slice(1).trim()});
    if(r&&r.ok){
      window._lastCopilotCells=r.cells||[];
      out.innerHTML=`<div class='af-asst'>${renderMarkdown(r.reply||'')}</div>`;
    }else out.innerHTML=`<div class='hero-quote mono'>ERR: ${esc(r&&r.error||'failed')}</div>`;
  }else if(q.startsWith('(')||q.startsWith(':')){
    if(window.LoomuxNative&&window.LoomuxNative.evalLocal&&q.startsWith('(loomux.mobile/')){
      out.innerHTML=`<div class='hero-quote mono' style='max-height:260px'>phone> ${esc(q)}\\n=> ${esc(window.LoomuxNative.evalLocal(q))}</div>`;
      return;
    }
    const r=await apiPost({op:'eval',host:'local',code:q});
    out.innerHTML=`<div class='hero-quote mono' style='max-height:260px'>host> ${esc(q)}\\n=> ${esc(r.ok?r.value:'ERR: '+r.error)}</div>`;
  }else if(q.startsWith('/')){
    const r=await apiPost({op:'mesh-grep',pattern:q.slice(1)});
    out.innerHTML=`<div class='hero-quote mono' style='max-height:260px'>${esc(JSON.stringify(r.matches||[],null,2))}</div>`;
  }else if(q.startsWith('+peer ')){
    const v=q.slice(6).trim();const[name,hp]=v.split('=');const[host,port]=(hp||'').split(':');
    await apiPost({op:'mesh-add',name,host,port:parseInt(port||'7744',10)});toast('Added '+name);refresh(true);
  }
}

async function setBucket(tabId,bucket){
  const item=(state.triage||[]).find(x=>(x.host||'local')==='local'&&String(x.tab_id)===String(tabId));
  const prevBucket=item?(item.bucket||'active'):'active';
  openActions='';
  if(item)item.bucket=bucket;
  haptic(bucket==='archived'?'done':'light');
  render(true);
  apiPost({op:'set-triage-bucket',tab_id:tabId,bucket,note:''}).then(()=>refresh(true));
  const lbl=bucket==='parked'?'Parked session':bucket==='archived'?'Archived session':'Restored to Now';
  toast(lbl, prevBucket!==bucket ? ()=>{
    if(item)item.bucket=prevBucket;
    render(true);
    apiPost({op:'set-triage-bucket',tab_id:tabId,bucket:prevBucket,note:''}).then(()=>refresh(true));
  } : null);
}

async function archiveInbox(id){
  const removed=(state.messages||[]).filter(m=>(m.thread||m.id)===id||m.id===id);
  state.messages=(state.messages||[]).filter(m=>(m.thread||m.id)!==id&&m.id!==id);
  buildThreads();haptic('done');render(true);
  apiPost({op:'archive-inbox',id}).then(()=>refresh(true));
  toast('Archived thread', ()=>{
    state.messages=(state.messages||[]).concat(removed);
    buildThreads();render(true);
    apiPost({op:'archive-inbox',id,undo:true}).then(()=>refresh(true));
  });
}
async function archiveOpenThread(){
  const t=threadsCache[openThreadIdx];if(!t)return;
  closeSheet('msgBackdrop');archiveInbox(t.id);
}

function samePaneNeedsInput(pane){
  return (state.triage||[]).some(x=>samePane(x,pane)&&['blocked','stuck','error'].includes(x.state));
}
function renderVtPromptBar(){
  const bar=document.getElementById('vtPromptBar');if(!bar)return;
  const ps=(state.prompts||[]).filter(p=>p.quick);
  const all=state.prompts||[];
  const list=ps.length?ps:all.slice(0,5);
  if(!openPane||openPane.host!=='local'||openPane.snapMode||openPane.needsInput||!list.length){bar.style.display='none';bar.innerHTML='';return;}
  bar.style.display='flex';
  bar.innerHTML=list.map(p=>`<button class='btn sm' onclick=\"runMobilePrompt('${attrArg(p.id)}','${attrArg(p.title)}')\">${esc(p.title)}</button>`).join('');
}
async function runMobilePrompt(id,title){
  if(!openPane||openPane.host!=='local'||openPane.snapMode||openPane.needsInput)return;
  haptic('light');
  try{
    const r=await apiPost({op:'run-prompt',id,target:openPane.id});
    toast(r?.ok?'Sent: '+title:(r?.error||'Prompt rejected'));setTimeout(pollPane,200);
  }catch(_){toast('Delivery unknown · check the terminal');}
}

window._peekCells=[];
async function runPeekCell(idx,where){
  const code=window._peekCells[idx]||'';
  const out=document.getElementById('peekCellOut_'+idx);
  if(out){out.style.display='block';out.textContent='Running on '+where+'...';}
  haptic('light');
  if(where==='phone'){
    if(window.LoomuxNative&&window.LoomuxNative.evalCell){
      try{const j=JSON.parse(window.LoomuxNative.evalCell(code));if(out)out.textContent=(j.ok?('[phone '+j.ms+'ms] '+j.result):('[phone err] '+j.error));}
      catch(e){if(out)out.textContent='[phone] '+String(e);}
    }else if(window.LoomuxNative&&window.LoomuxNative.evalLocal){
      if(out)out.textContent='[phone] '+window.LoomuxNative.evalLocal(code);
    }else{if(out)out.textContent='On-device Enchant available in Loomux Android APK';}
  }else{
    const r=await apiPost({op:'eval',host:'local',code});
    if(out)out.textContent='[host] '+(r.ok?(r.value||r.result||'(ok)'):('err: '+(r.error||'failed')));
  }
}
function renderPeekOrg(text){
  window._peekCells=[];
  const re=/#\\+begin_src\\s+(ec|bl|clojure|lisp)[^\\n]*\\n([\\s\\S]*?)#\\+end_src/gi;
  let last=0,m,html='';
  while((m=re.exec(text))!==null){
    if(m.index>last)html+='<div>'+esc(text.slice(last,m.index))+'</div>';
    const idx=window._peekCells.length;const code=m[2].trim();window._peekCells.push(code);
    html+=`<div style='margin:8px 0;padding:8px;border:1px solid var(--line-strong);border-radius:8px;background:var(--surface)'><div style='display:flex;justify-content:space-between;align-items:center;margin-bottom:6px;gap:6px'><span class='mono' style='font-size:10px;color:var(--ink-3)'>cell #${idx+1}</span><div style='display:flex;gap:6px'><button class='btn sm mono' onclick='runPeekCell(${idx},\"phone\")'>${ico('play',12)} Phone</button><button class='btn sm mono accent' onclick='runPeekCell(${idx},\"workstation\")'>${ico('play',12)} Host</button></div></div><pre class='mono' style='margin:0;white-space:pre-wrap;font-size:11.5px'>${esc(code)}</pre><pre id='peekCellOut_${idx}' class='mono' style='display:none;margin:6px 0 0;padding:6px;border-top:1px dashed var(--line-strong);font-size:11px;color:var(--accent)'></pre></div>`;
    last=re.lastIndex;
  }
  if(last<text.length)html+='<div>'+esc(text.slice(last))+'</div>';
  return html||esc(text);
}
async function openPeek(path){
  const bd=document.getElementById('peekBackdrop');bd.classList.add('open');
  const pin=document.getElementById('peekPathIn');if(pin)pin.value=path||'ROSTER.ec.org';
  const body=document.getElementById('peekBody');body.textContent='Loading...';
  const r=await fetch('/api/peek?path='+encodeURIComponent(path||'ROSTER.ec.org')).then(x=>x.json()).catch(()=>({ok:false,error:'fetch failed'}));
  document.getElementById('peekTitle').textContent=r.name||'File Peek';
  if(!r.ok){body.textContent='Error: '+(r.error||'not found');return;}
  body.innerHTML=renderPeekOrg(r.content||'');
}

window._notifPreset={};window._notifScope={};
function setNotifPreset(id,p){window._notifPreset[id]=p;render(true);}
function setNotifScope(id,s){window._notifScope[id]=s;}
async function approveNotif(id){
  const n=(state.notifications||[]).find(x=>x.id===id)||{};
  const payload={op:'approve-notification',id};
  if(n.kind==='grant-request'){
    payload.preset=window._notifPreset[id]||n.preset||'full';
    payload.scope=(window._notifScope[id]!==undefined)?window._notifScope[id]:(n.scope||'');
  }
  haptic('approve');
  const r=await apiPost(payload);
  toast(r&&r.ok?('Approved'+(n.kind==='grant-request'?' & shared via Inbox':'')):('ERR: '+(r&&r.error||'failed')));
  await refresh(true);
}
async function dismissNotif(id){haptic('light');await apiPost({op:'dismiss-notification',id});toast('Dismissed');await refresh(true);}

let peersTab='mine',sharePreset='full',shareScope='';
function openPeers(){document.getElementById('peersBackdrop').classList.add('open');renderPeersSheet();}
function setPeersTab(t){haptic('light');peersTab=t;renderPeersSheet();}
function setSharePreset(p){haptic('light');sharePreset=p;renderPeersSheet();}
function setShareScope(s){shareScope=s;const inp=document.getElementById('shareScopeIn');if(inp)inp.value=s;renderPeersSheet();}
async function grantTeammate(user,notify){
  const sc=(document.getElementById('shareScopeIn')?document.getElementById('shareScopeIn').value:shareScope).trim();
  shareScope=sc;haptic('approve');
  const r=await apiPost({op:'grant-create',grantee:user,preset:sharePreset,scope:sc,notify:!!notify});
  if(r&&r.ok){toast(notify?('Shared with @'+user):('Granted @'+user));await refresh(true);renderPeersSheet();}
  else toast('ERR: '+(r&&r.error||'failed'));
}
async function revokeTeammate(user){haptic('light');await apiPost({op:'grant-revoke',grantee:user});toast('Revoked @'+user);await refresh(true);renderPeersSheet();}
async function notifyTeammate(user){const r=await apiPost({op:'grant-send-inbox',grantee:user});toast(r&&r.ok?('Invite sent to @'+user):('ERR: '+(r&&r.error||'failed')));}
function copyText(txt,lbl){haptic('light');try{navigator.clipboard.writeText(txt);toast(lbl||'Copied');}catch(_){prompt('Copy:',txt);}}
async function acceptInvite(uri,name){haptic('approve');const r=await apiPost({op:'peer-connect',uri});if(r&&r.ok){toast('Connected to @'+name);await refresh(true);renderPeersSheet();}else toast('ERR: '+(r&&r.error||'failed'));}
async function connectUriInput(){const inp=document.getElementById('peerUriIn');const uri=inp?inp.value.trim():'';if(!uri)return;const r=await apiPost({op:'peer-connect',uri});if(r&&r.ok){if(inp)inp.value='';toast('Connected');await refresh(true);renderPeersSheet();}else toast('ERR: '+(r&&r.error||'invalid URI'));}
async function disconnectPeer(name){await apiPost({op:'peer-remove',name});toast('Disconnected @'+name);await refresh(true);renderPeersSheet();}
async function evalOnPeer(name){
  const code=prompt('Evaluate Enchant expression on @'+name+' REPL:','(map :name (*tabs*))');if(!code)return;
  const r=await apiPost({op:'mesh-eval',peer:name,code});
  const box=document.getElementById('peerReplOut');
  if(box)box.textContent='@'+name+'> '+code+'\\n=> '+(r&&r.ok?r.value:('ERR: '+(r&&r.error||'failed')));
  toast(r&&r.ok?'REPL ok':'REPL error');
}
function renderPeersSheet(){
  const body=document.getElementById('peersBody');if(!body)return;
  const grants=state.grants||[];const grantBy={};grants.forEach(g=>{grantBy[g.grantee]=g;});
  const users=state.workstation_users||[];const peers=state.peers||[];const invites=state.invites||[];
  if(peersTab==='mine'){
    const projChips=['',...new Set((state.triage||[]).filter(t=>!t.host||t.host==='local').map(t=>t.project||t.tab_name).filter(Boolean))].slice(0,6);
    const presets=[['view','View (read)'],['pair','Pair (read+write)'],['full','Full + REPL']];
    let h=`<div class='sec-lbl'><span>Access Preset</span></div><div style='display:flex;gap:6px;flex-wrap:wrap'>`+
      presets.map(([k,lbl])=>`<button class='chip ${sharePreset===k?'active':''}' onclick=\"setSharePreset('${k}')\">${lbl}</button>`).join('')+`</div>`;
    h+=`<div class='sec-lbl'><span>Scope Filter</span></div><input class='field' id='shareScopeIn' type='text' value='${esc(shareScope)}' placeholder='All sessions (or project name)' oninput='shareScope=this.value'><div style='display:flex;gap:6px;flex-wrap:wrap'>`+
      projChips.map(c=>`<button class='chip ${shareScope===c?'active':''}' onclick=\"setShareScope('${attrArg(c)}')\">${c||'All'}</button>`).join('')+`</div>`;
    h+=`<div class='sec-lbl'><span>Workstation Teammates</span><span class='mono'>${users.length}</span></div>`;
    if(!users.length)h+=`<div class='empty'>No teammates discovered.</div>`;
    else h+=`<div class='group'>`+users.map(u=>{
      const g=grantBy[u.user];
      const status=g?`Shared · ${(g.caps||[]).join(',')}${g.scope?' · '+g.scope:''}`:'Private';
      return `<div class='row' style='cursor:default'><div class='avatar ${g?'task':''}'>${esc((u.user||'?').slice(0,2).toUpperCase())}</div><div class='row-body'><div class='row-top'><span class='row-title'>@${esc(u.user)}</span><span class='micro ${g?'done':''}'>${g?'SHARED':'PRIVATE'}</span></div><div class='row-sub'>${esc(status)}</div><div style='display:flex;gap:6px;flex-wrap:wrap;margin-top:6px'>`+
        (g ? `<button class='btn sm' onclick=\"notifyTeammate('${esc(u.user)}')\">${ico('inbox',13)} Send Inbox</button><button class='btn sm' onclick=\"copyText('${esc(g.connect_uri||'')}','Copied URI')\">${ico('copy',13)} URI</button><button class='btn sm' onclick=\"revokeTeammate('${esc(u.user)}')\">Revoke</button>`
           : `<button class='btn sm accent' onclick=\"grantTeammate('${esc(u.user)}',true)\">${ico('users',13)} Share & Notify</button><button class='btn sm' onclick=\"grantTeammate('${esc(u.user)}',false)\">Grant Only</button>`)+
        `</div></div></div>`;
    }).join('')+`</div>`;
    body.innerHTML=h;
  }else{
    let h='';
    if(invites.length){
      h+=`<div class='sec-lbl'><span>Inbox Share Invites</span><span class='mono'>${invites.length}</span></div><div class='group'>`+
        invites.map(inv=>`<div class='row' style='cursor:default'><div class='avatar task'>${esc((inv.from||'?').slice(0,2).toUpperCase())}</div><div class='row-body'><div class='row-top'><span class='row-title'>@${esc(inv.name)}</span><span class='micro'>${esc(inv.scope||'all')}</span></div><div class='row-sub'>${esc((inv.caps||[]).join(', '))}</div><div style='display:flex;gap:6px;margin-top:6px'>${inv.connected?`<span class='micro done'>Connected</span>`:`<button class='btn sm accent' onclick=\"acceptInvite('${esc(inv.uri)}','${esc(inv.name)}')\">${ico('check',13)} Accept & Connect</button>`}</div></div></div>`).join('')+`</div>`;
    }
    h+=`<div class='sec-lbl'><span>Connected Peer REPLs</span><span class='mono'>${peers.length}</span></div>`;
    if(!peers.length)h+=`<div class='empty'>No peer sessions connected yet.</div>`;
    else h+=`<div class='group'>`+peers.map(p=>`<div class='row' style='cursor:default'><div class='avatar'>${esc((p.name||'?').slice(0,2).toUpperCase())}</div><div class='row-body'><div class='row-top'><span class='row-title'>@${esc(p.name)}</span><span class='micro done'>${esc(p.host)}:${p.port}</span></div><div class='row-sub'>${esc(p.scope||'all sessions')} · ${esc((p.caps||[]).join(','))}</div><div style='display:flex;gap:6px;margin-top:6px'><button class='btn sm' onclick=\"evalOnPeer('${esc(p.name)}')\">${ico('terminal',13)} REPL</button><button class='btn sm' onclick=\"disconnectPeer('${esc(p.name)}')\">Disconnect</button></div></div></div>`).join('')+`</div>`;
    h+=`<pre id='peerReplOut' class='mono' style='margin:0;white-space:pre-wrap;font-size:11.5px;padding:8px;border-radius:8px;background:var(--sunken);border:1px solid var(--line);min-height:24px'>Tap REPL on any peer to evaluate Enchant remotely.</pre>`;
    h+=`<div class='sec-lbl'><span>Connect by Invite URI</span></div><div style='display:flex;gap:6px'><input class='field' id='peerUriIn' type='text' placeholder='loomux://peer?name=ahmed&host=...'><button class='btn sm accent' onclick='connectUriInput()'>Connect</button></div>`;
    body.innerHTML=h;
  }
}

async function actPane(pid,host,text,lbl){
  haptic(lbl&&lbl.toLowerCase().includes('reject')?'heavy':'approve');
  if(await deliverKeys({id:pid,host},text,false)){toast(lbl);setTimeout(()=>refresh(true),220);}
}

// ── Agent Feed + Terminal Inspector ──────────────────────────────────────────

function autoGrow(el){
  if(!el)return;
  const feed=document.getElementById('agentFeed');
  const pinned=el.id==='vtInput'&&feed.scrollHeight-feed.scrollTop-feed.clientHeight<56;
  el.style.height='auto';
  el.style.height=Math.min(112,Math.max(44,el.scrollHeight+2))+'px';
  if(pinned)feed.scrollTop=feed.scrollHeight;
}

// WKWebView can shrink only the visual viewport when the keyboard opens.
function fitKeyboard(){
  const viewport=window.visualViewport;
  if(!viewport||viewport.scale!==1)return;
  const root=document.documentElement;
  const keyboard=innerHeight-viewport.height>100;
  root.style.setProperty('--visible-height',keyboard?viewport.height+'px':'100dvh');
  root.style.setProperty('--visible-top',keyboard?viewport.offsetTop+'px':'0px');
}
window.visualViewport?.addEventListener('resize',fitKeyboard);
window.visualViewport?.addEventListener('scroll',fitKeyboard);
fitKeyboard();

function stepVtFont(delta){
  vtFontSize=Math.max(9.5,Math.min(16.5,vtFontSize+delta));
  document.documentElement.style.setProperty('--vt-fs',vtFontSize+'px');
  try{localStorage.setItem('loom-vt-fs',String(vtFontSize));}catch(_){}
  haptic('light');
  if(openPane&&openPane.viewMode==='vt'&&!openPane.snapMode){cancelPaneRead();openPane.lastHash='';pollPane();}
}

function measureVtViewport(){
  const stage=document.getElementById('vtStage');
  if(!stage)return {cols:48,rows:28};
  const probe=document.createElement('span');
  probe.style.cssText='position:absolute;visibility:hidden;white-space:pre;font:inherit';
  probe.textContent='0000000000';
  stage.appendChild(probe);
  const cw=probe.getBoundingClientRect().width/10||6.9;
  const ch=probe.getBoundingClientRect().height||15.8;
  stage.removeChild(probe);
  const w=Math.max(180,(stage.clientWidth||window.innerWidth)-22);
  const h=Math.max(180,(stage.clientHeight||320)-20);
  return {cols:Math.max(28,Math.floor(w/cw)),rows:Math.max(14,Math.floor(h/ch))};
}
function applyVtModeUi(){
  const st=document.getElementById('vtStage'),btn=document.getElementById('vtModeBtn');
  if(st){st.classList.toggle('fit',vtMode==='fit');st.classList.toggle('full',vtMode==='full');}
  if(btn)btn.textContent=vtMode==='fit'?'FIT':'1:1';
}
function toggleVtMode(){
  vtMode=vtMode==='fit'?'full':'fit';applyVtModeUi();haptic('light');
  toast(vtMode==='fit'?'Mobile viewport fit':'Desktop 1:1 viewport');
  if(openPane&&openPane.viewMode==='vt'&&!openPane.snapMode){cancelPaneRead();openPane.lastHash='';pollPane();}
}

function setPaneViewMode(mode){
  if(!openPane)return;
  if(openPane.snapMode){openPane.viewMode=mode;toggleSnapMode();return;}
  if(openPane.viewMode===mode)return;
  cancelPaneRead();
  haptic('light');
  openPane.viewMode=mode;
  openPane.lastHash='';
  openPane.firstPoll=true;
  syncPaneChrome();
  if(!openPane.snapMode)pollPane();
}

function syncPaneChrome(){
  if(!openPane)return;
  const isFeed=openPane.viewMode==='agent'&&!openPane.snapMode;
  document.getElementById('snapToggleBtn').innerHTML=openPane.snapMode?ico('terminal',17)+'Back to live':ico('history',17)+'Snapshot history';
  document.getElementById('modeFeedBtn').classList.toggle('active',openPane.viewMode==='agent');
  document.getElementById('modeVtBtn').classList.toggle('active',openPane.viewMode==='vt');
  document.getElementById('agentFeed').style.display=isFeed?'flex':'none';
  document.getElementById('vtStage').style.display=isFeed?'none':'block';
  document.getElementById('vtTermControls').style.display=(!isFeed&&!openPane.snapMode)?'flex':'none';
  document.getElementById('readerOptions').hidden=!isFeed;
  if(!isFeed)toggleReaderTools(false);
  document.getElementById('feedPromptJumpBtn').style.display=isFeed?'':'none';
  document.getElementById('feedJumpBtn').style.display='none';
  document.getElementById('promptJumpPop').style.display='none';
  document.querySelector('#vtBackdrop .sheet-foot').style.display=openPane.snapMode?'none':'';
  document.getElementById('vtAttach').style.display=openPane.host==='local'?'':'none';
  document.getElementById('paneModeSeg').style.display=openPane.snapMode?'none':'flex';
  showPaneMeta(openPane.snapMode?'History':'Connecting…');
  syncFreezeBtn();
  renderVtPromptBar();
  if(!isFeed){
    document.getElementById('agentApprovalHost').style.display='none';
    document.getElementById('agentChipsBar').style.display='none';
  }
}

const paneDrafts=new Map();
function samePane(item,pane){
  return String(item.pane_id)===String(pane.id)&&(item.host||'local')===pane.host;
}
function showPaneMeta(label,stale=false){
  const el=document.getElementById('vtMeta');
  const agent=openPane.harness;
  const text=(openPane.host==='local'?agent.charAt(0).toUpperCase()+agent.slice(1):openPane.host)+' · '+label;
  if(el.textContent!==text)el.textContent=text;
  el.classList.toggle('stale',stale);
}
function leavePane(){
  clearInterval(vtTimer);
  cancelPaneRead();
  if(!openPane)return;
  const txt=document.getElementById('vtInput').value;
  if(txt)paneDrafts.set(openPane.key,txt);else paneDrafts.delete(openPane.key);
  openPane=null;
}
async function openVt(pid,host,name,startSnap,harness){
  leavePane();
  host=host||'local';
  expandedBlocks.clear();
  for(const id of ['vtStage','agentApprovalHost','agentChipsBar']){
    const el=document.getElementById(id);el.replaceChildren();el.style.display='none';
  }
  haptic('light');
  const found=(state.triage||[]).find(x=>samePane(x,{id:pid,host}));
  const h=harness||(found&&found.harness)||'shell';
  const review=found&&['blocked','stuck','error'].includes(found.state)&&!found.approval?.options?.length;
  const defaultMode=(!startSnap&&!review&&isAgentHarness(h))?'agent':'vt';
  openPane={id:pid,host,needsInput:!!review||found?.state==='blocked',key:JSON.stringify([host,String(pid)]),name:name||'Session',harness:h,viewMode:defaultMode,snapMode:!!startSnap,snaps:[],firstPoll:true,lastHash:''};
  document.getElementById('vtTitle').textContent=openPane.name;
  document.getElementById('vtBackdrop').classList.add('open');
  document.getElementById('snapBar').style.display=startSnap?'flex':'none';

  const inp=document.getElementById('vtInput');
  document.getElementById('vtSend').disabled=false;
  if(inp){inp.value=paneDrafts.get(openPane.key)||'';inp.placeholder=isAgentHarness(h)?'Message…':'Command…';autoGrow(inp);}
  const af=document.getElementById('agentFeed');if(af)af.innerHTML='';
  togglePaneMenu(false);
  toggleSessions(false);
  toggleReaderTools(false);
  applyVtModeUi();
  syncPaneChrome();
  vtTimer=setInterval(pollPane,900);
  if(startSnap)await loadSnaps();else await pollPane();
}
function closeVt(){leavePane();closeSheet('vtBackdrop');}

function hasActiveSelectionIn(el){
  try{
    const sel=window.getSelection();
    if(!sel||sel.isCollapsed||!sel.toString().trim())return false;
    return el&&el.contains(sel.anchorNode);
  }catch(_){return false;}
}

window._codeSnips=[];
function renderMarkdown(md){
  const src=String(md||'');
  const fenceRe=/```([a-zA-Z0-9_-]*)\\n([\\s\\S]*?)```/g;
  let last=0,m,out='';
  while((m=fenceRe.exec(src))!==null){
    if(m.index>last)out+=renderInlineMd(src.slice(last,m.index));
    const idx=window._codeSnips.length;
    window._codeSnips.push(m[2]);
    const lang=m[1]||'code';
    out+=`<div class='af-code-wrap'><div class='af-code-hdr mono'><span>${esc(lang)}</span><button class='tool-pill' style='height:24px;padding:0 8px;font-size:11px' onclick='copyCodeSnip(${idx})'>${ico('copy',12)} Copy</button></div><pre class='af-code-pre mono'>${esc(m[2])}</pre></div>`;
    last=fenceRe.lastIndex;
  }
  if(last<src.length)out+=renderInlineMd(src.slice(last));
  return out;
}
function copyCodeSnip(idx){copyText(window._codeSnips[idx]||'','Copied code');}
function fmtInline(t){
  // Markup in code spans must stay literal, including URLs and asterisks.
  return t.split(/(`[^`]+`)/g).map((part,index)=>index%2
    ? '<code>'+esc(part.slice(1,-1))+'</code>'
    : esc(part)
      .replace(/\\*\\*([^*]+)\\*\\*/g,'<strong>$1</strong>')
      .replace(/\\[([^\\]]+)\\]\\((https?:\\/\\/[^)]+)\\)/g,'<a href=\"$2\" target=\"_blank\" rel=\"noopener\">$1</a>')
      .replace(/(^|\\s)(https?:\\/\\/[^\\s<]+)/g,'$1<a href=\"$2\" target=\"_blank\" rel=\"noopener\">$2</a>')
  ).join('');
}
function renderInlineMd(txt){
  const lines=txt.split('\\n');
  let html='',inUl=false,inOl=false;
  const paragraph=[];
  function flushParagraph(){
    if(!paragraph.length)return;
    html+='<p>'+paragraph.join('')+'</p>';
    paragraph.length=0;
  }
  function closeLists(){
    if(inUl){html+='</ul>';inUl=false;}
    if(inOl){html+='</ol>';inOl=false;}
  }
  function closeBlock(){flushParagraph();closeLists();}
  for(let i=0;i<lines.length;i++){
    const raw=lines[i];
    const t=raw.trim();
    if(!t){closeBlock();continue;}
    if(t.startsWith('|')&&i+1<lines.length&&/^\\|[\\s:|-]+\\|?$/.test(lines[i+1].trim())){
      closeBlock();
      const splitRow=r=>r.trim().replace(/^\\||\\|$/g,'').split('|').map(c=>c.trim());
      const hdr=splitRow(t);
      let tbl='<div class=\"af-tbl-wrap\"><table class=\"af-tbl\"><thead><tr>'+hdr.map(c=>'<th>'+fmtInline(c)+'</th>').join('')+'</tr></thead><tbody>';
      i+=2;
      while(i<lines.length&&lines[i].trim().startsWith('|')){
        const cells=splitRow(lines[i]);
        tbl+='<tr>'+cells.map(c=>'<td>'+fmtInline(c)+'</td>').join('')+'</tr>';
        i++;
      }
      i--;
      tbl+='</tbody></table></div>';
      html+=tbl;
      continue;
    }
    if(/^(-{3,}|\\*{3,})$/.test(t)){closeBlock();html+='<hr class=\"af-hr\">';continue;}
    if(t.startsWith('> ')){closeBlock();html+='<blockquote class=\"af-quote\">'+fmtInline(t.slice(2))+'</blockquote>';continue;}
    const heading=t.match(/^(#{1,6})\\s+(.+)$/);
    if(heading){
      closeBlock();
      const tag='h'+Math.min(4,heading[1].length+1);
      html+='<'+tag+'>'+fmtInline(heading[2])+'</'+tag+'>';
      continue;
    }
    const bulletM=raw.match(/^(\\s*)[-*•]\\s+(.*)$/);
    if(bulletM){
      flushParagraph();
      if(inOl){html+='</ol>';inOl=false;}
      if(!inUl){html+='<ul>';inUl=true;}
      const indent=Math.min(32,Math.floor((bulletM[1]||'').length/2)*12);
      html+='<li'+(indent?(' style=\"margin-left:'+indent+'px\"'):'')+'>'+fmtInline(bulletM[2])+'</li>';
      continue;
    }
    const numM=raw.match(/^\\s*\\d+\\.\\s+(.*)$/);
    if(numM){
      flushParagraph();
      if(inUl){html+='</ul>';inUl=false;}
      if(!inOl){html+='<ol>';inOl=true;}
      html+='<li>'+fmtInline(numM[1])+'</li>';
      continue;
    }
    closeLists();
    if(paragraph.length)paragraph.push(lines[i-1].endsWith('  ')?'<br>':' ');
    paragraph.push(fmtInline(t));
  }
  closeBlock();
  return html;
}

function toggleToolBlock(bid){
  haptic('light');
  if(expandedBlocks.has(bid))expandedBlocks.delete(bid);else expandedBlocks.add(bid);
  const body=document.getElementById('tb_'+bid);
  if(body)body.style.display=expandedBlocks.has(bid)?'block':'none';
}

function renderFeedBlockHtml(b,idx){
  const bid=esc(b.id||('b'+idx));
  if(b.type==='user'){
    return `<div class='af-user'>${esc(b.text||'')}</div>`;
  }else if(b.type==='assistant'){
    const author=openPane.harness;
    const byline=idx&&openPane.lastBlocks[idx-1]?.type==='assistant'?'':`<span class='agent-byline'>${ico('sparkles',15)}${esc(author)}</span>`;
    return `<div class='af-asst'>${byline}${renderMarkdown(b.markdown||'')}</div>`;
  }else if(b.type==='tool'&&b.name==='Thought'){
    return `<div class='af-thought mono'><span>✦</span><span>${esc(b.target||'Thought')}</span></div>`;
  }else if(b.type==='tool'){
    const isOpen=expandedBlocks.has(b.id||('b'+idx));
    const dot=b.status==='error'?'err':b.status==='running'?'info pulse':'';
    const bodyTxt=[b.detail||'',b.output?('Output:\\n'+b.output):''].filter(Boolean).join('\\n\\n');
    return `<div class='af-tool'><div class='af-tool-hdr' onclick=\"toggleToolBlock('${bid}')\"><span class='led ${dot}'></span>${ico('wrench',13)}<span class='af-tool-name mono'>${esc(b.name||'Tool')}</span><span class='af-tool-tgt mono'>${esc(b.target||'')}</span><span class='chev'>${ico('chevron-down',14)}</span></div><div class='af-tool-body mono' id='tb_${bid}' style='display:${isOpen?'block':'none'}'>${esc(bodyTxt||'(no details)')}</div></div>`;
  }else if(b.type==='diff'){
    const lns=String(b.patch||'').split('\\n').map(ln=>{
      const cls=ln.startsWith('+')?'add':ln.startsWith('-')?'del':'';
      return `<div class='af-diff-ln ${cls}'>${esc(ln)}</div>`;
    }).join('');
    return `<div class='af-diff'><div class='af-diff-hdr mono'><span style='overflow:hidden;text-overflow:ellipsis;white-space:nowrap'>${esc(b.file||'diff')}</span><span style='display:flex;gap:6px;flex-shrink:0'><span style='color:var(--success)'>+${b.added||0}</span><span style='color:var(--danger)'>-${b.removed||0}</span></span></div><div class='af-diff-body mono'>${lns}</div></div>`;
  }
  return '';
}

function onFeedScroll(){
  const feed=document.getElementById('agentFeed'),jb=document.getElementById('feedJumpBtn');
  if(!feed||!jb||!openPane||openPane.snapMode||openPane.viewMode!=='agent')return;
  jb.style.bottom=(feed.parentElement.clientHeight-feed.offsetTop-feed.offsetHeight+12)+'px';
  const dist=feed.scrollHeight-feed.scrollTop-feed.clientHeight;
  jb.style.display=(dist>85)?'inline-flex':'none';
}
function jumpFeedBottom(){
  const feed=document.getElementById('agentFeed'),jb=document.getElementById('feedJumpBtn');
  if(feed)feed.scrollTo({top:feed.scrollHeight,behavior:'smooth'});
  if(jb)jb.style.display='none';
}

let readingSize=17;
try{readingSize=Number(localStorage.getItem('loom-reading-size'))||17;}catch(_){}
function applyReadingSize(){
  readingSize=Math.min(23,Math.max(15,readingSize));
  const feed=document.getElementById('agentFeed');
  const pinned=feed.scrollHeight-feed.clientHeight-feed.scrollTop<56;
  document.documentElement.style.setProperty('--reading-size',readingSize+'px');
  document.getElementById('readingSize').textContent=readingSize;
  if(pinned)feed.scrollTop=feed.scrollHeight;
}
function adjustReadingSize(delta){
  readingSize=delta?readingSize+delta:17;
  applyReadingSize();
  try{localStorage.setItem('loom-reading-size',String(readingSize));}catch(_){}
}
applyReadingSize();
function togglePaneMenu(show=document.getElementById('paneMenu').hidden){
  document.getElementById('paneMenu').hidden=!show;
  document.getElementById('paneMenuButton').setAttribute('aria-expanded',String(show));
  if(show){toggleSessions(false);toggleReaderTools(false);}
}
document.addEventListener('click',e=>{
  if(!openPane)return;
  if(!e.target.closest('#paneMenu,#paneMenuButton'))togglePaneMenu(false);
  if(openPane.showSessions&&!e.target.closest('#paneSwitcherBar,#sessionPicker'))toggleSessions(false);
  if(!e.target.closest('#feedPromptJumpBtn,#promptJumpPop'))document.getElementById('promptJumpPop').style.display='none';
});
function toggleReaderTools(show=document.getElementById('readerTools').hidden){
  document.getElementById('readerTools').hidden=!show;
  document.getElementById('readerOptions').setAttribute('aria-expanded',String(show));
  if(show)toggleSessions(false);
}
function toggleSessions(show=!openPane?.showSessions){
  if(!openPane)return;
  openPane.showSessions=show;
  document.getElementById('sessionPicker').setAttribute('aria-expanded',String(show));
  if(show)toggleReaderTools(false);
  renderPaneSwitcher();
}
function renderPaneSwitcher(){
  const bar=document.getElementById('paneSwitcherBar');
  if(!bar||!openPane)return;
  const items=groupedSessions().flatMap(g=>g.items);
  const single=!items.length||(items.length===1&&samePane(items[0],openPane));
  document.getElementById('sessionPicker').disabled=single;
  if(single||!openPane.showSessions){bar.style.display='none';return;}
  bar.style.display='flex';
  const sig=JSON.stringify(items.map(it=>[it.host,it.pane_id,it.tab_name,it.state,it.frozen,it.harness]));
  if(openPane.switcherSig===sig)return;
  openPane.switcherSig=sig;
  bar.innerHTML=items.map(it=>{
    const act=samePane(it,openPane);
    const dot=ledCls(it.state);
    const frz=(it.frozen||it.state==='frozen')?'❄ ':'';
    return `<button class='pane-sw-pill ${act?'active':''}' onclick=\"openVt('${attrArg(it.pane_id)}','${attrArg(it.host||'local')}','${attrArg(it.tab_name||'Session')}',false,'${attrArg(it.harness||'shell')}')\"><span class='led ${dot}'></span><span class='mono'>${harnessCode(it.harness)}</span><span>${frz}${it.host&&it.host!=='local'?esc(it.host)+' · ':''}${esc(it.tab_name||'Session')}</span></button>`;
  }).join('');
  bar.querySelector('.active')?.scrollIntoView({block:'nearest',inline:'nearest'});
}

function syncFreezeBtn(){
  const btn=document.getElementById('vtFreezeBtn');
  if(!btn||!openPane)return;
  const cur=(state.triage||[]).find(x=>samePane(x,openPane));
  const frz=!!(cur&&(cur.frozen||cur.state==='frozen'));
  btn.style.display=openPane.host==='local'&&!openPane.snapMode?'':'none';
  btn.innerHTML=ico(frz?'play':'pause',17)+(frz?'Thaw session':'Freeze session');
  btn.title=frz?'Thaw frozen session':'Freeze idle session (0% CPU)';
}

async function togglePaneFreeze(){
  if(!openPane||openPane.host!=='local')return;
  const cur=(state.triage||[]).find(x=>samePane(x,openPane));
  const frz=!!(cur&&(cur.frozen||cur.state==='frozen'));
  const op=frz?'thaw-pane':'freeze-pane';
  haptic('light');
  const r=await apiPost({op,target:openPane.id,host:openPane.host}).catch(()=>null);
  if(r&&r.ok){toast(frz?'Thawed session':'Frozen session (0% CPU)');await refresh(true);syncFreezeBtn();}
  else toast('ERR: '+(r&&r.error||'unavailable'));
}

function togglePromptJump(){
  const pop=document.getElementById('promptJumpPop');
  if(!pop||!openPane)return;
  if(pop.style.display==='flex'){pop.style.display='none';return;}
  const prompts=(openPane.lastBlocks||[]).map((b,i)=>({b,i})).filter(x=>x.b.type==='user');
  if(!prompts.length){toast('No user prompts in feed yet');return;}
  pop.innerHTML=prompts.map((x,n)=>`<button class='prompt-jump-item' onclick='scrollToFeedBlock(${x.i})'><span class='mono' style='color:var(--accent)'>#${n+1}</span> ${esc((x.b.text||'').slice(0,72))}</button>`).join('');
  pop.style.display='flex';
}
function scrollToFeedBlock(idx){
  const pop=document.getElementById('promptJumpPop');if(pop)pop.style.display='none';
  const el=document.querySelector('#agentFeed [data-bidx=\"'+idx+'\"]');
  if(el)el.scrollIntoView({behavior:'smooth',block:'start'});
}

async function uploadVtFile(inp){
  if(!openPane||openPane.host!=='local'||!inp||!inp.files||!inp.files[0])return;
  const pane=openPane;
  const f=inp.files[0];inp.value='';
  if(f.size>6*1024*1024){toast('Image too large (max 6 MB)');return;}
  toast('Uploading '+f.name+'...');
  const reader=new FileReader();
  reader.onload=async()=>{
    try{
      const b64=String(reader.result||'').split(',')[1]||'';
      const r=await fetch('/api/upload',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({name:f.name,data:b64})});
      const j=await r.json();
      if(pane!==openPane){toast('Session changed · image not attached');return;}
      if(j&&j.ok&&j.path){
        const ti=document.getElementById('vtInput');
        if(ti){ti.value=(ti.value?(ti.value+' '):'')+j.path;autoGrow(ti);ti.focus();}
        toast('Attached '+f.name);
      }else toast('Upload failed');
    }catch(_){toast('Upload error');}
  };
  reader.readAsDataURL(f);
}

function appendOptimisticUser(txt){
  const feed=document.getElementById('agentFeed');
  if(!feed||!openPane||openPane.viewMode!=='agent')return;
  const wrap=document.createElement('div');
  wrap.dataset.bid='__opt__';
  wrap.innerHTML=`<div class='af-user optimistic'>${esc(txt)}</div>`;
  feed.appendChild(wrap);
  feed.scrollTop=feed.scrollHeight;
}

function renderAgentFeed(j){
  const feed=document.getElementById('agentFeed');
  if(!feed)return;
  if(hasActiveSelectionIn(feed))return;
  const atBottom=openPane.firstPoll||(feed.scrollHeight-feed.scrollTop-feed.clientHeight<56);
  const prevTop=feed.scrollTop;
  window._codeSnips=[];
  const blocks=j.blocks||[];
  openPane.lastBlocks=blocks;
  if(!blocks.length){
    feed.innerHTML=`<div class='empty' style='padding:36px 16px'><div>${esc(j.summary||'No conversation turns yet.')}</div><button class='btn sm' onclick=\"setPaneViewMode('vt')\">${ico('terminal',14)} Open Terminal View</button></div>`;
  }else{
    const desired=[];
    const occurrences=new Map();
    blocks.forEach((b,idx)=>{
      const inner=renderFeedBlockHtml(b,idx);
      const id=String(b.id||('b'+idx)),n=occurrences.get(id)||0;
      occurrences.set(id,n+1);
      if(inner)desired.push({key:JSON.stringify([id,n]),idx,inner});
    });
    if(j.activity&&j.activity.state==='working'){
      desired.push({key:'__activity__',idx:-1,inner:`<div class='af-activity'><span style='display:inline-flex;align-items:center;gap:8px'><span class='led info pulse'></span>${esc(j.activity.label||'Working...')}</span><button class='btn sm reject' style='height:28px;padding:0 10px' onclick=\"sendKey('\\x1b')\">${ico('stop',12)} Stop</button></div>`});
    }
    const existing=new Map();
    Array.from(feed.children).forEach(ch=>{if(ch.dataset&&ch.dataset.bid)existing.set(ch.dataset.bid,ch);});
    const usedKeys=new Set();
    desired.forEach((item,pos)=>{
      usedKeys.add(item.key);
      let node=existing.get(item.key);
      if(!node){
        node=document.createElement('div');
        node.dataset.bid=item.key;
        node.dataset.bidx=String(item.idx);
        node.dataset.sig=item.inner;
        node.innerHTML=item.inner;
      }else{
        node.dataset.bidx=String(item.idx);
        if(node.dataset.sig!==item.inner){
          node.dataset.sig=item.inner;
          node.innerHTML=item.inner;
        }
      }
      if(feed.children[pos]!==node){
        feed.insertBefore(node,feed.children[pos]||null);
      }
    });
    Array.from(feed.children).forEach(ch=>{
      const k=ch.dataset&&ch.dataset.bid;
      if(!k||!usedKeys.has(k))feed.removeChild(ch);
    });
  }
  // Anchored Approval Card
  const apHost=document.getElementById('agentApprovalHost');
  if(apHost){
    if(j.approval&&j.approval.options&&j.approval.options.length){
      apHost.style.display='block';
      apHost.innerHTML=`<div class='af-approval'><div style='display:flex;align-items:center;justify-content:space-between;gap:8px'><strong style='font-size:13px;display:inline-flex;align-items:center;gap:6px'>${ico('alert',14)} ${esc(j.approval.title||'Needs Approval')}</strong><span class='micro blocked'>ACTION</span></div>`+
        (j.approval.detail?`<div class='hero-quote mono' style='max-height:76px'>${esc(j.approval.detail)}</div>`:'')+
        `<div style='display:flex;gap:6px;flex-wrap:wrap'>`+
        j.approval.options.map(o=>`<button class='btn sm ${o.style==='approve'?'approve':o.style==='reject'?'reject':''}' style='flex:1' onclick=\"sendApprovalOpt('${attrArg(o.keys)}','${attrArg(o.label)}')\">${esc(o.label)}</button>`).join('')+
        `</div></div>`;
    }else if(j.state==='blocked'){
      apHost.style.display='block';
      apHost.innerHTML=`<div class='af-activity'>Needs input<button class='btn sm' onclick=\"setPaneViewMode('vt')\">Review terminal</button></div>`;
    }else{apHost.style.display='none';apHost.innerHTML='';}
  }
  // Quick Reply Chips
  const chBar=document.getElementById('agentChipsBar');
  if(chBar){
    const chips=j.approval||j.state==='blocked'?[]:(j.chips||[]);
    if(chips.length){
      chBar.style.display='flex';
      chBar.innerHTML=chips.map(c=>`<button class='chip' onclick=\"sendQuickChip('${attrArg(c)}')\">${esc(c)}</button>`).join('');
    }else{chBar.style.display='none';chBar.innerHTML='';}
  }
  openPane.needsInput=!!j.approval||j.state==='blocked';
  renderVtPromptBar();
  if(atBottom){feed.scrollTop=feed.scrollHeight;const jb=document.getElementById('feedJumpBtn');if(jb)jb.style.display='none';}
  else{feed.scrollTop=prevTop;onFeedScroll();}
  openPane.firstPoll=false;
}

async function deliverKeys(pane,text,enter){
  try{
    const result=await apiPost({op:'send-keys',target:pane.id,host:pane.host,text,enter});
    if(!result?.ok){toast(result?.error||'Message rejected');return false;}
    if(openPane===pane){pane.lastHash='';setTimeout(pollPane,160);}
    return true;
  }catch(_){toast('Delivery unknown · check the terminal before retrying');return false;}
}
async function sendApprovalOpt(keys,lbl){
  const pane=openPane;
  if(!pane||pane.approving||pane.snapMode)return;
  pane.approving=true;
  haptic('light');
  try{if(await deliverKeys(pane,keys,false))toast(lbl);}
  finally{pane.approving=false;}
}
function sendQuickChip(txt){sendVtLine(txt);}

let paneRead=null;
function cancelPaneRead(){
  if(paneRead)paneRead.abort();
  paneRead=null;
}
async function pollPane(){
  const pane=openPane;
  if(!pane||paneRead||pane.snapMode||document.hidden)return;
  const agent=pane.viewMode==='agent';
  const stage=document.getElementById(agent?'agentFeed':'vtStage');
  const controller=paneRead=new AbortController();
  const timeout=setTimeout(()=>controller.abort(),8000);
  try{
    const qs=new URLSearchParams({id:pane.id,host:pane.host,format:agent?'agent':'html'});
    if(!agent){
      const vp=measureVtViewport();
      qs.set('cols',vp.cols);qs.set('rows',vp.rows);qs.set('mode',vtMode);
    }
    const r=await fetch('/api/pane?'+qs,{signal:controller.signal,cache:'no-store'});
    const j=await r.json();
    if(paneRead!==controller||pane!==openPane)return;
    if(!r.ok||!j.ok)throw new Error(j.error||'Session unavailable');
    setConnState(true);
    const selected=hasActiveSelectionIn(stage);
    const banner=document.getElementById('vtSelBanner');
    if(banner)banner.style.display=selected?'inline-block':'none';
    const source=agent?(j.source==='transcript'?'Transcript':'Screen feed'):(j.mode==='full'?'Desktop':'Fit');
    showPaneMeta(selected?'Selection paused':source+(j.conversation?.duplicate?' · Shared thread':''));
    if(selected){
      if(agent&&j.hash!==pane.lastHash){
        document.getElementById('agentApprovalHost').style.display='none';
        document.getElementById('agentChipsBar').style.display='none';
        pane.lastHash='';
      }
      return;
    }
    if(j.hash&&j.hash===pane.lastHash)return;
    if(agent)renderAgentFeed(j);
    else{
      const atBottom=pane.firstPoll||(stage.scrollHeight-stage.scrollTop-stage.clientHeight<48);
      const prevTop=stage.scrollTop;
      stage.innerHTML=`<div class='sel-banner' id='vtSelBanner'>Selection paused</div>`+(j.content||'<pre>(empty)</pre>');
      stage.scrollTop=atBottom?stage.scrollHeight:prevTop;
      pane.firstPoll=false;
    }
    pane.lastHash=j.hash||'';
  }catch(_){
    if(paneRead!==controller)return;
    showPaneMeta('Reconnecting…',true);
    document.getElementById('agentApprovalHost').style.display='none';
    document.getElementById('agentChipsBar').style.display='none';
    pane.lastHash='';
    setConnState(false);
  }finally{clearTimeout(timeout);if(paneRead===controller)paneRead=null;}
}
document.addEventListener('visibilitychange',()=>{
  if(document.hidden){if(!openPane?.snapMode)cancelPaneRead();}else{refresh(false);pollPane();}
});
window.addEventListener('resize',()=>{if(openPane&&openPane.viewMode==='vt'&&!openPane.snapMode){openPane.lastHash='';pollPane();}});

async function toggleSnapMode(){
  if(!openPane)return;
  haptic('light');
  cancelPaneRead();
  openPane.snapMode=!openPane.snapMode;
  openPane.firstPoll=true;
  document.getElementById('vtStage').replaceChildren();
  document.getElementById('snapBar').style.display=openPane.snapMode?'flex':'none';

  syncPaneChrome();
  if(openPane.snapMode)await loadSnaps();else{openPane.lastHash='';await pollPane();}
}
async function loadSnaps(){
  if(!openPane)return;
  const pane=openPane;
  const controller=paneRead=new AbortController();
  const timeout=setTimeout(()=>controller.abort(),8000);
  try{
    const r=await fetch('/api/snapshots?'+new URLSearchParams({id:pane.id,host:pane.host}),{signal:controller.signal});
    const j=await r.json();
    if(paneRead!==controller)return;
    if(!r.ok||!j.ok)throw new Error();
    pane.snaps=j.snapshots||[];
    const sl=document.getElementById('snapSlider');sl.max=Math.max(0,pane.snaps.length-1);sl.value=sl.max;
    renderSelectedSnap();
  }catch(_){if(paneRead===controller)showPaneMeta('History unavailable',true);}
  finally{clearTimeout(timeout);if(paneRead===controller)paneRead=null;}
}
function renderSelectedSnap(){
  if(!openPane)return;
  const s=openPane.snaps||[],st=document.getElementById('vtStage'),l=document.getElementById('snapLabel');
  if(!s.length){l.textContent='0/0';st.innerHTML='<pre>(No snapshots yet)</pre>';return;}
  const x=s[parseInt(document.getElementById('snapSlider').value,10)]||s[s.length-1];
  l.textContent=`tx #${x.tx} (${x.reason})`;st.innerHTML=x.html||`<pre>${esc(x.plain)}</pre>`;
}
async function sendKey(k){
  if(!openPane)return;
  haptic('light');
  if(!openPane.snapMode)await deliverKeys(openPane,k,false);
}

window._bioCbs={};
function askBiometricIfNeeded(text,cb){
  if(!(window.LoomuxNative&&window.LoomuxNative.classifyLocal&&window.LoomuxNative.requestBiometric)){cb(true);return;}
  try{
    const cl=JSON.parse(window.LoomuxNative.classifyLocal(text));
    if(cl&&cl.requires_biometric){
      const id='bio_'+Date.now();window._bioCbs[id]=cb;
      window.LoomuxNative.requestBiometric('Confirm Sensitive Command',text.slice(0,90),id);return;
    }
  }catch(_){}
  cb(true);
}
window.__loomuxBioResult=function(id,ok){const cb=window._bioCbs[id];delete window._bioCbs[id];if(cb)cb(!!ok);};

function sendVtLine(chip){
  const i=document.getElementById('vtInput'),pane=openPane;
  const txt=chip??i.value;
  if(!pane||pane.snapMode||pane.sending||!txt.trim())return;
  const button=document.getElementById('vtSend');
  pane.sending=true;button.disabled=true;
  askBiometricIfNeeded(txt,async(ok)=>{
    try{
      if(!ok){toast('Cancelled');return;}
      if(openPane!==pane||pane.snapMode)return;
      haptic('light');
      if(!await deliverKeys(pane,txt,true))return;
      if(openPane!==pane){
        if(chip==null&&paneDrafts.get(pane.key)===txt)paneDrafts.delete(pane.key);
        return;
      }
      if(chip==null&&i.value===txt){i.value='';autoGrow(i);}
      if(!pane.snapMode)appendOptimisticUser(txt);
    }finally{pane.sending=false;if(openPane===pane)button.disabled=false;}
  });
}

let voicePane=null;
function startVoice(target){
  voicePane=target==='vt'?openPane:null;
  haptic('light');
  if(window.LoomuxNative&&window.LoomuxNative.startVoiceInput){window.LoomuxNative.startVoiceInput(target||'copilot');return;}
  const SR=window.SpeechRecognition||window.webkitSpeechRecognition;
  if(!SR){toast('Voice input requires Loomux Android or SpeechRecognition');return;}
  const r=new SR();r.lang='en-US';r.onresult=(e)=>{const t=e.results[0][0].transcript;window.__loomuxVoiceResult(t,target||'copilot');};r.start();toast('Listening...');
}
window.__loomuxVoiceResult=async function(text,target){
  if(!text)return;
  if(target==='vt'){
    if(!openPane||openPane!==voicePane){toast('Session changed · dictation cancelled');return;}
    const i=document.getElementById('vtInput');
    if(i){i.value=(i.value?(i.value+' '):'')+text;autoGrow(i);i.focus();}
    toast('Dictated: '+text.slice(0,40));return;
  }
  let route='copilot';
  if(window.LoomuxNative&&window.LoomuxNative.classifyLocal){
    try{const cl=JSON.parse(window.LoomuxNative.classifyLocal(text));if(cl&&cl.route)route=cl.route;}catch(_){}
  }
  if(route.startsWith('session:')){
    const sid=route.slice(8);
    askBiometricIfNeeded(text,async(ok)=>{
      if(!ok){toast('Cancelled');return;}
      await apiPost({op:'send-keys',target:sid,host:'local',text,enter:true});
      toast('Voice sent to session');
    });
  }else{
    openOmni();
    const oi=document.getElementById('omniIn');
    if(oi){oi.value='@'+text;runOmni();}
  }
};

window._pendingShare=null;
window.__loomuxShare=function(raw){
  try{
    const p=typeof raw==='string'?JSON.parse(raw):raw;
    window._pendingShare=p;
    const prev=document.getElementById('sharePreview');
    if(prev)prev.textContent=(p.title?p.title+'\\n':'')+(p.text||'')+(p.image_b64?'\\n[Image attached]':'');
    let badge='Ready to route';
    if(window.LoomuxNative&&window.LoomuxNative.classifyLocal){
      try{const cl=JSON.parse(window.LoomuxNative.classifyLocal(p.text||p.title||''));if(cl&&cl.route)badge='Local route: '+cl.route+(cl.requires_biometric?' · biometric':'');}catch(_){}
    }
    const b=document.getElementById('shareBadge');if(b)b.textContent=badge;
    document.getElementById('shareBackdrop').classList.add('open');
  }catch(_){toast('Share parse error');}
};
async function routeShare(kind){
  const p=window._pendingShare;if(!p)return;
  let target=kind;
  if(kind==='active'){
    if(openPane&&openPane.host!=='local'){toast('Select a local session to share');return;}
    const firstActive=(state.triage||[]).find(x=>(x.host||'local')==='local'&&(x.bucket||'active')==='active');
    const act=openPane?openPane.id:(firstActive?firstActive.pane_id:'');
    target=act?('session:'+act):'copilot';
  }
  haptic('approve');
  const r=await fetch('/api/share',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({target,title:p.title||'Shared from Android',text:p.text||'',image_b64:p.image_b64||''})}).then(x=>x.json()).catch(()=>({ok:false}));
  if(r.ok){closeSheet('shareBackdrop');window._pendingShare=null;}
  toast(r.ok?('Shared to '+(r.routed||kind)):'Share failed');
}

function openNativeSheet(){
  document.getElementById('nativeBackdrop').classList.add('open');
  const el=document.getElementById('nativeStats');
  if(window.LoomuxNative&&window.LoomuxNative.evalLocal)el.textContent=window.LoomuxNative.evalLocal(':status');
  else el.textContent='Native Enchant Android runtime not detected.';
}
function nativeToggleOverlay(){if(window.LoomuxNative&&window.LoomuxNative.toggleOverlay){const on=window.LoomuxNative.toggleOverlay();toast(on?'Floating bubble ON':'Floating bubble OFF');}}
function nativeSyncNow(){if(window.LoomuxNative&&window.LoomuxNative.syncNow){window.LoomuxNative.syncNow();toast('Synced init.ec + Datoms');setTimeout(openNativeSheet,400);}}
function nativeTestBio(){if(window.LoomuxNative&&window.LoomuxNative.requestBiometric){const id='t_'+Date.now();window._bioCbs[id]=(ok)=>toast(ok?'Biometric verified':'Biometric cancelled');window.LoomuxNative.requestBiometric('Loomux Biometric Gate','Verify identity for sensitive agent ops',id);}}
function nativeHaptic(k){if(window.LoomuxNative&&window.LoomuxNative.haptic){window.LoomuxNative.haptic(k);toast('Haptic: '+k);}}

// Fixed Android Back button & Notification Deep-Links
window.__loomuxBack=function(){
  if(openPane){closeVt();return true;}
  const ids=['newSessBackdrop','msgBackdrop','omniBackdrop','peekBackdrop','shareBackdrop','nativeBackdrop','peersBackdrop','settingsBackdrop'];
  for(const id of ids){
    const el=document.getElementById(id);
    if(el&&el.classList.contains('open')){closeSheet(id);return true;}
  }
  if(activeTab!=='triage'){setTab('triage');return true;}
  return false;
};
window.__loomuxOpen=function(target){
  if(!target)return;
  if(target==='inbox'){setTab('inbox');return;}
  if(target==='voice'){startVoice('copilot');return;}
  if(target==='now'){setTab('triage');return;}
  if(target.startsWith('session:')){
    const sid=target.slice(8);
    setTab('triage');
    const tryOpen=()=>{
      const m=(state.triage||[]).find(x=>String(x.pane_id)===String(sid)||String(x.tab_id)===String(sid));
      if(m)openVt(m.pane_id,m.host||'local',m.tab_name||'Session',false,m.harness||'shell');
      else openVt(sid,'local','Session '+sid,false,'claude');
    };
    if(state.triage&&state.triage.length)tryOpen();else setTimeout(tryOpen,350);
  }
};

hydrateFromLocalDatoms();
refresh(true).then(()=>{
  const p=new URLSearchParams(location.search).get('open');
  if(p)window.__loomuxOpen(p);
});
connectTailnetStream();
setInterval(()=>{if(!document.hidden)refresh(false);},2200);
if('serviceWorker' in navigator){navigator.serviceWorker.register('/sw.js').catch(()=>{});}

(async function bootEnchantWasm(){
  if(window.LoomuxNative&&window.LoomuxNative.hasEnchantRuntime&&window.LoomuxNative.hasEnchantRuntime())return;
  try{
    const enc=new TextEncoder(),dec=new TextDecoder();let mem=null;
    const rd=(ptr,len)=>dec.decode(new Uint8Array(mem.buffer,ptr,len));
    const imports={env:{
      ec_dom_op:()=>{},ec_ws_send_bin:()=>{},
      ec_storage_put:(kp,kl,vp,vl)=>{try{localStorage.setItem('ec:'+rd(kp,kl),rd(vp,vl));}catch(_){}},
      ec_storage_get:(kp,kl,op,oc)=>{try{const v=localStorage.getItem('ec:'+rd(kp,kl));if(v==null)return -1;const b=enc.encode(v);const n=Math.min(b.length,oc);new Uint8Array(mem.buffer,op,n).set(b.subarray(0,n));return n;}catch(_){return -1;}},
      ec_now_ms:()=>Date.now(),ec_log:(p,l)=>console.log('[EnchantWASM]',rd(p,l))
    }};
    const [wRes,imgRes]=await Promise.all([fetch('/enchant-browser.wasm'),fetch('/loomux.ecimg')]);
    if(!wRes.ok)return;
    const wBytes=await wRes.arrayBuffer();
    const {instance}=await WebAssembly.instantiate(wBytes,imports);
    const ex=instance.exports;mem=ex.memory;
    if(imgRes.ok){
      const ib=new Uint8Array(await imgRes.arrayBuffer());
      const ip=ex.ec_alloc(ib.length);new Uint8Array(mem.buffer,ip,ib.length).set(ib);
      ex.ec_boot_ecimg(ip,ib.length);ex.ec_free(ip,ib.length);
    }
    window.LoomuxWasm={
      ready:true,
      evalLocal(code){
        const b=enc.encode(String(code||''));const ptr=ex.ec_alloc(b.length);
        new Uint8Array(mem.buffer,ptr,b.length).set(b);ex.ec_eval(ptr,b.length);ex.ec_free(ptr,b.length);
        return rd(ex.ec_res_ptr(),ex.ec_res_len());
      }
    };
  }catch(e){console.warn('[EnchantWASM] init skipped:',e);}
})();"))

(defn render-page []
  (str "<!DOCTYPE html>"
       (hiccup->html
         [:html {:lang "en" :data-system "garden"}
          [:head
           [:meta {:charset "utf-8"}]
           [:meta {:name "viewport" :content "width=device-width,initial-scale=1,viewport-fit=cover"}]
           [:meta {:name "apple-mobile-web-app-capable" :content "yes"}]
           [:meta {:name "apple-mobile-web-app-status-bar-style" :content "black-translucent"}]
           [:meta {:name "apple-mobile-web-app-title" :content "Stellar"}]
           [:meta {:name "theme-color" :content "#111110"}]
           [:link {:rel "manifest" :href "/manifest.json"}]
           [:link {:rel "apple-touch-icon" :href "/icon.svg"}]
           [:title "Stellar"]
           [:style loom-css]]
          [:body
           [:div {:class "app"}
            [:div {:class "scroll"}
             [:header {:class "hdr"}
              [:div {:class "hdr-left"}
               [:div {:class "hdr-kicker mono"}
                [:span {:class "led" :id "connDot"}]
                [:span {:id "sessKicker"} "LOOM"]
                [:span {:class "sync-pill mono" :id "syncPill"} "SYNC"]]
               [:h1 {:class "hdr-title" :id "pageTitle"} "Sessions"]]
              [:div {:class "hdr-tools"}
               [:button {:class "icon-btn" :onclick "openOmni()" :title "Search & Command" :aria-label "Search"} (icon-svg :search 17)]
               [:button {:class "icon-btn" :onclick "startVoice('copilot')" :title "Voice to Prism" :aria-label "Voice"} (icon-svg :mic 17)]
               [:button {:class "icon-btn" :onclick "openSettings()" :title "Settings & Tools" :aria-label "Settings"} (icon-svg :sliders 17)]]]
             [:button {:class "conn-banner" :style "min-height:44px;width:100%" :id "connBanner" :onclick "refresh(true)"} "Offline · Last known state · Retry"]
             [:div {:id "nowBar"}
              [:div {:class "now-modes"}
               [:div {:class "seg-pill" :role "group" :aria-label "Group sessions"}
                [:button {:class "seg-opt" :data-now-mode "project" :onclick "changeNow('project')"} "Project"]
                [:button {:class "seg-opt" :data-now-mode "status" :onclick "changeNow('status')"} "Status"]
                [:button {:class "seg-opt" :data-now-mode "parked" :onclick "changeNow('parked')"} "Parked " [:span {:id "parkedCount"}]]]
               [:button {:class "icon-btn" :onclick "openNewSession()" :aria-label "New Session"} (icon-svg :plus 20)]]
              [:div {:class "now-search"}
               [:label (icon-svg :search 15)
                [:input {:id "nowSearch" :type "search" :aria-label "Filter sessions" :placeholder "Filter sessions" :autocomplete "off" :oninput "filterNow(this.value)"}]]
               [:button {:id "nowAttention" :onclick "focusNeeds()"}]
               [:button {:id "nowFold" :onclick "foldNow()"} "Collapse"]]]
             [:main {:id "mainView"}]]
            [:button {:class "fab" :style "display:none" :id "fabBtn" :onclick "openNewSession()" :title "New Session" :aria-label "New Session"} (icon-svg :plus 24)]
            [:nav {:class "tabbar"}
             [:button {:class "tab-btn" :id "nav-today" :onclick "setTab('today')"}
              [:span {:class "ico-wrap"} (icon-svg :sparkles 19) [:span {:class "nav-badge" :id "badge-today"}]] "Today"]
             [:button {:class "tab-btn active" :id "nav-triage" :onclick "setTab('triage')"}
              [:span {:class "ico-wrap"} (icon-svg :zap 19) [:span {:class "nav-badge" :id "badge-triage"}]] "Sessions"]
             [:button {:class "tab-btn" :id "nav-inbox" :onclick "setTab('inbox')"}
              [:span {:class "ico-wrap"} (icon-svg :inbox 19) [:span {:class "nav-badge" :id "badge-inbox"}]] "Inbox"]
             [:button {:class "tab-btn" :id "nav-projects" :onclick "setTab('projects')"}
              [:span {:class "ico-wrap"} (icon-svg :layers 19)] "Projects"]]]
           (motif-new-session)
           (motif-thread-reader)
           (motif-omnibar)
           (motif-vt-inspector)
           (motif-settings-sheet)
           (motif-peek)
           (motif-share-sheet)
           (motif-native-sheet)
           (motif-peers-sheet)
           [:div {:class "toast" :id "toast"}]
           [:script loom-js]]])))

(defn render-connect-page [origin]
  (let [pair-url (str "loomux://pair?url=" origin)]
    (str "<!DOCTYPE html>"
         (hiccup->html
           [:html {:lang "en" :data-system "cassette-braun"}
            [:head
             [:meta {:charset "utf-8"}]
             [:meta {:name "viewport" :content "width=device-width,initial-scale=1,maximum-scale=1,viewport-fit=cover"}]
             [:title "Connect to Loomux"]
             [:style (str loom-css
                          ".connect-wrap{max-width:440px;margin:0 auto;padding:32px 20px 44px;display:flex;flex-direction:column;gap:14px}"
                          ".connect-card{background:var(--surface);border:1px solid var(--line);border-radius:var(--r-group);padding:20px}"
                          ".connect-btn{display:flex;align-items:center;justify-content:center;gap:10px;width:100%;height:48px;border-radius:var(--r-ctrl);font-weight:700;font-size:14.5px;text-decoration:none;cursor:pointer;border:1px solid var(--line-strong);box-sizing:border-box}"
                          ".connect-btn.pri{background:var(--accent);color:var(--accent-ink);border-color:transparent}"
                          ".connect-btn.sec{background:var(--raised);color:var(--ink)}"
                          ".step-list{display:flex;flex-direction:column;gap:8px;font-size:13px;color:var(--ink-2);line-height:1.45}"
                          ".step-n{display:inline-block;width:22px;color:var(--accent);font-weight:700}")]]
            [:body
             [:div {:class "connect-wrap"}
              [:div {:class "hdr-kicker mono"}
               [:span {:class "led"}]
               "LOOMUX · MOBILE PAIRING"]
              [:h1 {:class "hdr-title" :style "margin:0"} "Get Loomux Mobile"]
              [:div {:style "font-size:14px;color:var(--ink-2);line-height:1.45"}
               "Enchant-Native mobile harness with structured agent feeds, live terminal zoom, on-device Enchant runtime, and one-tap triage."]
              [:div {:id "iosBlock" :style "display:flex;flex-direction:column;gap:12px"}
               [:div {:class "connect-card" :style "display:flex;flex-direction:column;gap:10px"}
                [:div {:class "sec-lbl mono" :style "margin:0"} "IPHONE / IPAD · INSTANT INSTALL"]
                [:a {:class "connect-btn pri" :href "/"} (icon-svg :zap 16) "Open Loomux App (iOS PWA)"]
                [:a {:class "connect-btn sec" :href pair-url} (icon-svg :link 16) "Native iOS Installed? One-Tap Pair"]
                [:a {:class "connect-btn sec" :href "/loomux.ipa"} (icon-svg :download 16) "Download Loomux.ipa (AltStore / SideStore)"]]
               [:div {:class "connect-card"}
                [:div {:class "sec-lbl mono" :style "margin:0 0 10px"} "IPHONE 10-SECOND INSTALL"]
                [:div {:class "step-list"}
                 [:div [:span {:class "step-n mono"} "01"] "Tap Open Loomux App above in Safari."]
                 [:div [:span {:class "step-n mono"} "02"] "Tap Share at the bottom, then tap Add to Home Screen."]
                 [:div [:span {:class "step-n mono"} "03"] "Launch Loomux from your Home Screen."]]]]
              [:div {:id "androidBlock" :style "display:flex;flex-direction:column;gap:12px"}
               [:div {:class "connect-card" :style "display:flex;flex-direction:column;gap:10px"}
                [:div {:class "sec-lbl mono" :style "margin:0"} "ANDROID · ENCHANT-NATIVE APK"]
                [:a {:class "connect-btn pri" :href "/loomux.apk"} (icon-svg :download 16) "Download Loomux.apk"]
                [:a {:class "connect-btn sec" :href pair-url} (icon-svg :link 16) "Already Installed? One-Tap Pair"]
                [:a {:class "connect-btn sec" :href "/"} (icon-svg :globe 16) "Open in Mobile Browser"]]
               [:div {:class "connect-card"}
                [:div {:class "sec-lbl mono" :style "margin:0 0 10px"} "ANDROID QUICK SETUP"]
                [:div {:class "step-list"}
                 [:div [:span {:class "step-n mono"} "01"] "Tap Download Loomux.apk and install it on your phone."]
                 [:div [:span {:class "step-n mono"} "02"] "Open Loomux — it auto-discovers this workstation over Tailscale (or tap One-Tap Pair above)."]
                 [:div [:span {:class "step-n mono"} "03"] "Allow notifications for instant alerts whenever an agent waits for you."]]]]
              [:div {:class "mono" :style "font-size:11px;color:var(--ink-3);text-align:center"}
               (str "Server: " origin)]
              [:script "if(/Android/i.test(navigator.userAgent)){var a=document.getElementById('androidBlock'),i=document.getElementById('iosBlock');if(a&&i&&a.parentNode)a.parentNode.insertBefore(a,i);}"]]]]))))
