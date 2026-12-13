;; Native single-output workspace shell. Window ownership comes from the
;; launching systemd slice, never from whichever row is active at map time.
(ns ecwm.workspace
  (:require [clojure.string :as str]
            [ecwm.wayland :as wl]
            [ecwm.output :as output]
            [ecwm.shaders :as sh]
            [ecwm.shell :as shell]
            [ecwm.wm :as wm]))

(def defaults
  {:sidebar {:width 268 :open true}
   :mod :super
   :capture-shortcuts false
   :theme :night
   :shaders {:crt? false}
   :font-size 11
   :column-width 0.49
   :accent 0xff70e1c4
   :projects []
   :apps [{:label "Browser" :argv ["@web"]}
          {:label "Shell" :argv ["foot" "-T" "Shell"]}
          {:label "Editor" :argv ["foot" "-T" "Editor" "vim" "."]}]})

(defn- argv? [args]
  (and (vector? args) (seq args) (every? string? args) (not (str/blank? (first args)))))

(defn- project? [p]
  (and (map? p) (string? (:name p)) (not (str/blank? (:name p)))
       (string? (:directory p)) (not (str/blank? (:directory p)))
       (or (nil? (:command p)) (argv? (:command p)))
       (contains? #{nil "scroll" "tile" "monocle"} (:layout p))
       (or (nil? (:apps p)) (and (vector? (:apps p)) (every? argv? (:apps p))))))

(defn config []
  (let [path (ec.sys/env "ECWM_CONFIG")
        opts (if (and path (ec.fs/exists? path)) (read-string (ec.fs/read path)) {})
        projects (mapv (fn [p] (if (string? p) (read-string (ec.fs/read p)) p)) (or (:projects opts) []))
        cfg (assoc (merge defaults opts) :projects projects)
        side (merge (:sidebar defaults) (:sidebar opts))]
    (when-not (and (map? opts) (map? side) (or (true? (:open side)) (false? (:open side))) (number? (:width side))
                   (<= 180 (:width side) 480) (number? (:font-size cfg))
                   (<= 7 (:font-size cfg) 32) (number? (:column-width cfg))
                   (<= 0.25 (:column-width cfg) 1) (int? (:accent cfg))
                   (or (true? (:capture-shortcuts cfg)) (false? (:capture-shortcuts cfg)))
                   (contains? #{:alt :super} (:mod cfg))
                   (contains? #{:day :night :dusk} (:theme cfg))
                   (map? (:shaders cfg))
                   (every? (fn [[k v]] (and (contains? #{:crt? :glass? :aurora? :focus-aura? :night-fx? :frozen-fx?} k)
                                            (or (true? v) (false? v)))) (:shaders cfg))
                   (or (nil? (:projects opts)) (vector? (:projects opts)))
                   (every? project? projects)
                   (= (count projects) (count (set (map :name projects))))
                   (vector? (:apps cfg)) (<= (count (:apps cfg)) 10)
                   (every? (fn [a] (and (string? (:label a)) (vector? (:argv a))
                                        (seq (:argv a)) (every? string? (:argv a)))) (:apps cfg)))
      (throw "Invalid workspace configuration"))
    (assoc cfg :sidebar side)))

(defn px [st n] (int (+ 0.5 (* n (or (:density st) 1.0)))))
(defn side-width [st]
  (if (:rail-open st)
    (min (px st (get-in st [:config :sidebar :width]))
         (if (< (:width st) (px st 510)) (:width st) (- (:width st) (px st 310))))
    0))

(defn resize! [a]
  (let [st @a]
    (swap! a assoc :work-x (if (< (:width st) (px st 510)) 0 (side-width st)) :work-y (px st 62) :dirty? true)
    (wm/sync-window-sizes! a)
    (when (:focused st) (wm/scroll-to-window! a (:focused st) false))))

(defn reload! [a]
  (try
    (let [cfg (config)]
      (swap! a assoc :config cfg :theme (:theme cfg) :backdrop-key nil
             :shader-cfg (merge sh/default-shader-cfg {:crt? false} (:shaders cfg))
             :rail-open (get-in cfg [:sidebar :open]) :menu? false)
      (when-let [c (get-in @a [:host :c])] (output/capture! c (:capture-shortcuts cfg)))
      (resize! a)
      "ok")
    (catch e (str "Config error: " e))))

(defn- active [st] (first (filter #(= (get % "id") (:current st)) (:sessions st))))

(defn switch! [a uid]
  (let [st @a old (:current st) wid (:focused st)]
    (when (not= old uid)
      (when-let [w (get-in st [:windows wid])]
        (when-let [c (get-in st [:clients (:fd w)])]
          (wl/send-keyboard-leave! a c (:surf-id w))))
      (when old
        (swap! a assoc-in [:remember old] wid)
        (swap! a assoc-in [:layouts old] (:mode st)))
      (swap! a assoc :current uid :mode (or (get-in st [:layouts uid])
                    (get {"tile" :tile "monocle" :monocle}
                         (get (active (assoc st :current uid)) "layout")) :scroll) :workspace :all :focused nil :menu? false :dirty? true
             :ptr-btn-win nil :ptr-rbtn-win nil :ptr-mbtn-win nil
             :scroll-x 0.0 :scroll-target 0.0 :scroll-v 0.0)
      (let [wins (wm/visible-windows @a)
            last-id (get-in st [:remember uid])
            target (or (some #(when (= last-id (:id %)) last-id) wins) (:id (first wins)))]
        (when target (wm/focus-window! a target))
        (wm/sync-window-sizes! a)))))

(defn filter! [a ws]
  (let [st @a]
    (swap! a assoc :workspace ws :scroll-x 0.0 :scroll-target 0.0 :dirty? true)
    (let [wins (wm/visible-windows @a)]
      (when-not (some #(= (:focused st) (:id %)) wins)
        (when-let [w (get-in st [:windows (:focused st)])]
          (when-let [c (get-in st [:clients (:fd w)])]
            (wl/send-keyboard-leave! a c (:surf-id w))))
        (swap! a assoc :focused nil)
        (when (seq wins) (wm/focus-window! a (:id (first wins)))))
      (wm/sync-window-sizes! a))))

;; A result carries a stable action so clicks remain tied to the drawn row
;; even when the mux reports another window or an agent changes state.
(defn- choices [st]
  (let [rows (:sessions st)
        q (str/lower-case (or (:query st) ""))
        live (active st)
        files? (and (= :search (:panel st)) (str/starts-with? q "/"))
        entries (if files?
          (when (= (:source st) (:current st))
            (map (fn [path] [(str "/" path) "Edit file" [:add ["foot" "-T" path "vim" "--" path]]]) (:files st)))
          (concat
          (map (fn [r] [(get r "name") (get r "sub") [:session (get r "id")]]) rows)
          (when (= :search (:panel st))
            (concat
              (for [r rows w (wm/visible-windows (assoc st :current (get r "id") :workspace :all))]
                [(or (:title w) (:app-id w) "Window") (get r "name") [:window [(:owner w) (:id w)]]])
              (when (and live (not (get live "orphan")))
                (map (fn [app] [(:label app) "Launch" [:add (:argv app)]]) (get-in st [:config :apps])))
              (map (fn [project] [(:name project) "Open project" [:add ["@project" (:name project)]]])
                   (get-in st [:config :projects]))
              [["New session" "Create" [:add "new"]]
               ["Toggle sidebar" "Layout" [:sidebar]]
               ["Tiled layout" "Layout" [:layout :tile]]
               ["Scrolling layout" "Layout" [:layout :scroll]]
               ["Monocle layout" "Layout" [:layout :monocle]]
               ["Session overview" "Navigate" [:panel :overview]]]))))
        q (if files? (subs q 1) q)]
    (vec (filter (fn [[title sub]] (str/includes? (str/lower-case (str title " " sub)) q)) entries))))

(defn- grid [st]
  (let [d (:density st) w (int (/ (:width st) d)) h (int (/ (:height st) d))
        cols (max 1 (min 4 (count (:sessions st)) (quot w 400)))
        rows (max 1 (min 3 (quot (- h 182) 240)))]
    (if (= :search (:panel st)) [1 (max 1 (min 10 (quot (- h 195) 46)))] [cols rows])))

(defn move! [a delta]
  (let [n (count (choices @a))]
    (when (pos? n)
      (swap! a assoc :index (mod (+ (:index @a) delta) n) :dirty? true))))

(defn action! [a op arg]
  (case op
    :panel (swap! a assoc :panel arg :dirty? true :menu? false :control? false
                  :query "" :index (if (= arg :overview)
                    (or (first (keep-indexed #(when (= (get %2 "id") (:current @a)) %1) (:sessions @a))) 0) 0))
    :choose (do (action! a :panel nil)
                (action! a (first arg) (second arg)))
    :window (let [[uid wid] arg]
              (when (= uid (get-in @a [:windows wid :owner]))
                (action! a :session uid)
                (filter! a :all)
                (wm/focus-window! a wid)))
    :layout (do (swap! a assoc :mode arg :dirty? true) (resize! a))
    :sidebar (do (swap! a update :rail-open not) (resize! a))
    :session (do (switch! a arg)
                 (when-let [idx (first (keep-indexed #(when (= (get %2 "id") arg) %1) (:sessions @a)))]
                   (swap! a assoc :offset (max 0 (- idx 3))))
                 (when (< (:width @a) (px @a 510))
                   (swap! a assoc :rail-open false :dirty? true)))
    :menu (swap! a assoc :menu? (not (:menu? @a)) :dirty? true)
    :add (do (when (not= :all (:workspace @a)) (filter! a :all))
             (swap! a (fn [st] (-> st (assoc :menu? false :control? false :dirty? true)
                                     (update :requests conj [(:current st) arg])))))
    :step (let [rows (:sessions @a) n (count rows)
                i (or (first (keep-indexed #(when (= (get %2 "id") (:current @a)) %1) rows)) 0)]
            (when (pos? n)
              (let [idx (mod (+ i arg) n)]
                (switch! a (get (nth rows idx) "id"))
                (swap! a assoc :offset (max 0 (- idx 3))))))
    nil))

(defn key! [a kc _ks]
  (let [st @a ch (:ch (output/evdev->key-event kc false false)) q (:query st) cols (first (grid st))]
    (cond
      (= kc 1) (action! a :panel nil)
      (= kc 28) (when-let [entry (get (choices st) (:index st))]
                  (action! a :choose (nth entry 2)))
      (= kc 103) (move! a (- cols))
      (= kc 108) (move! a cols)
      (= kc 105) (move! a -1)
      (or (= kc 106) (= kc 15)) (move! a 1)
      (= kc 14) (swap! a assoc :query (subs q 0 (max 0 (dec (count q)))) :index 0 :dirty? true)
      (and ch (< (count q) 80))
      (swap! a assoc :query (str q ch) :index 0 :dirty? true))))

(defn wheel! [a delta]
  (let [st @a limit (max 0 (- (count (:sessions st)) (max 1 (quot (- (:height st) (px st 155)) (px st 58)))))]
    (swap! a assoc :offset (min limit (max 0 (+ (:offset st) delta))) :dirty? true)))

(defn sync! [a changed?]
  (when (or changed?
            (some (fn [row] (and (get row "orphan")
                   (not (some #(= (:owner %) (get row "id")) (vals (:windows @a))))))
                  (:sessions @a)))
    (let [data (ec.json/decode (ec.fs/read (ec.sys/env "ECWM_MODEL")))
          fresh (get data "rows")
          ;; A browser or editor can outlive its original shell.
          ids (set (map #(get % "id") fresh))
          owners (set (map :owner (vals (:windows @a))))
          extra (keep (fn [row]
                        (let [id (get row "id")]
                          (when (and (contains? owners id) (not (contains? ids id)))
                            (assoc row "sub" "Apps only" "orphan" true))))
                      (:sessions @a))
          rows (into (vec fresh) extra)
          uid (or (get data "select") (get (active (assoc @a :sessions rows)) "id")
                  (get (first rows) "id"))]
      (swap! a assoc :sessions rows :files (get data "files") :source (get data "source")
             :dirty? true :notice (get data "notice"))
      (switch! a uid)
      (when (get data "select")
        (swap! a assoc :offset (max 0 (- (count rows) 3))))
      (wheel! a 0)))
  (let [st @a h (:host st)]
    (when (:scaled? h) (swap! a assoc :requests []))
    (ec.json/encode
      {:path (:path h) :scale (:density st) :ready (boolean (:scaled? h))
       :width (:width st) :height (:height st) :sidebar (:work-x st)
       :files (boolean (and (= :search (:panel st)) (str/starts-with? (:query st) "/")))
       :current (:current st) :requests (:requests st) :font (get-in st [:config :font-size])
       :windows (mapv (fn [w] {:owner (:owner w) :app (:app-id w) :title (:title w)
                               :pid (:pid w) :focused (= (:id w) (:focused st))})
                      (vals (:windows st)))})))

(defn owner [st cg]
  (or (some (fn [r] (let [id (get r "id")]
                      (when (str/includes? (str cg) (str "/loom-delta-" id ".slice/")) id)))
            (:sessions st))
      (:current st)))

(defn- fit [s face size width]
  (let [s (str (or s ""))]
    (if (<= (:w (ec.gfx/measure-text s face size)) width) s
      (loop [n (min (count s) (quot (* width 2) size))]
        (let [t (str (subs s 0 n) "…")]
          (if (or (zero? n) (<= (:w (ec.gfx/measure-text t face size)) width)) t (recur (dec n))))))))

;; Draw a bundle of crossing threads into the cached rail texture. Use
;; the space between the last session and the window list, never the text.
(defn- weave! [fb st sw y0 y1]
  (let [p #(px st %) pal (sh/palette (:theme st))
        w (- sw (p 35)) mid (quot (+ y0 y1) 2)
        amp (min (p 58) (quot (- y1 y0) 3))
        step (max 1 (p 1))]
    (doseq [i (range 13)]
      (let [a (/ i 12.0)
            color (if (< i 7) (:accent pal) (:accent2 pal))]
        (loop [x 0 last-y nil]
          (when (< x w)
            (let [u (/ (double x) w)
                  fade (ec.math/sin (* 3.14159 u))
                  wave (+ (* 0.67 (ec.math/sin (+ (* u 5.6) (* a 3.1))))
                          (* 0.33 (ec.math/sin (- (* u 10.0) (* a 3.7)))))
                  y (+ mid (int (* amp wave)))
                  top (min y (or last-y y))
                  height (+ step (- (max y (or last-y y)) top))]
              (ec.gfx/fill-rect fb (+ (p 20) x) top step height
                                (sh/with-alpha color (int (* fade (if (= 0 (mod i 3)) 108 53)))))
              (recur (+ x step) y))))))))

;; Static rail glass lives in the same backdrop cache as the aurora mesh.
(defn chrome [st]
  (let [sw (if (:panel st) 0 (side-width st)) p #(px st %)
        y0 (p (+ 111 (* 58 (count (:sessions st)))))
        y1 (- (:height st) (p (+ 112 (* 38 (count (wm/visible-windows st))))))]
    (when (pos? sw)
      [[sw y0 y1 (:density st) (:glass? (:shader-cfg st))]
       (fn [fb]
         (sh/island! fb (p 9) (p 61) (- sw (p 14)) (- (:height st) (p 73))
                     (:theme st) (:shader-cfg st))
         (when (and (get-in st [:shader-cfg :aurora?]) (> (- y1 y0) (p 100)))
           (weave! fb st sw y0 y1)))])))

;; Use Delta's original bar model. Measure text and hit regions in logical
;; pixels so the same islands fit on a fractional-scale host output.
(defn- bar! [fb st width label hit]
  (let [p #(px st %) th (:theme st) cfg (:shader-cfg st) pal (sh/palette th)
        {:keys [left center right]} (shell/bar-items st)
        measure (fn [[kind text]]
                  (if (= kind :gauge) 22
                    (+ (if (= kind :pill) 19 2)
                       (:w (ec.gfx/measure-text text "sans-bold" 11)))))
        span (fn [items] (+ 16 (reduce + 0 (map #(+ 6 (measure %)) items))))
        draw (fn [x items]
               (sh/island! fb (p x) (p 8) (p (span items)) (p 40) th cfg)
               (loop [i (+ x 11) more items]
                 (when-let [[kind text color action selected] (first more)]
                   (let [n (measure (first more))]
                     (case kind
                       :gauge (ec.gfx/shader fb :radial-gauge (p i) (p 17) (p 22) (p 22)
                                {:pct (/ (max 0 (min 100 (or text 0))) 100.0)
                                 :fg color :track 0x448899bb :thick (p 3)})
                       :pill (let [style (sh/pill-style pal color (or selected (= (:hover st) action)))]
                               (sh/glow-pill! fb (p i) (p 16) (p n) (p 24)
                                 {:radius (p 6) :fill (:fill style) :border (:border style)
                                  :glow (or (:glow style) 0) :spread (p 8)})
                               (label (+ i 9) 21 (- n 12) text 11 (:text style) true)
                               (hit i 13 n 30 action))
                       (label i 21 (+ n 4) text 11 color true))
                     (recur (+ i n 6) (rest more))))))
        rail [:pill (if (> width 485) "✦ LOOM" "☰") :plain [:sidebar] (:rail-open st)]
        add [:pill "+ APPS" :mag [:menu] (:menu? st)]
        web [:pill "+ WEB" :plain [:add ["@web"]] false]
        right (vec (concat (cond (> width 1140) right (> width 845) (drop 5 right)
                                 (> width 470) (take-last 2 right) :else (take-last 1 right))
                           (when (> width 625) [web]) [add]))
        rx (- width 12 (span right))
        left (loop [items [rail] more (if (> width 760) (rest left) [])]
               (if (and (seq more) (< (span (conj items (first more))) (- rx 26)))
                 (recur (conj items (first more)) (rest more)) items))
        lx (+ 24 (span left))
        room (- rx lx 12)
        center (first (filter #(<= (span %) room)
                              [center (concat (take 1 center) (take-last 3 center))
                               (take-last 3 center) (take-last 2 center)]))]
    (draw 12 left)
    (when (seq center)
      (draw (max lx (min (- rx 12 (span center)) (quot (- width (span center)) 2))) center))
    (draw rx right)))

(defn- preview! [fb st win x y width height]
  (let [client (get-in st [:clients (:fd win)])
        sid (get-in client [:surfaces (:surf-id win) :buf])
        p #(px st %)]
    (when-let [buf (get-in client [:buffers sid])]
      (let [scale (min (/ (double (p width)) (max 1 (:w buf)))
                       (/ (double (p height)) (max 1 (:h buf))))
            dw (int (* scale (:w buf))) dh (int (* scale (:h buf)))]
        (ec.gfx/blit-shm fb (:pool buf) (:offset buf) (:w buf) (:h buf) (:stride buf) (:fmt buf)
                         (+ (p x) (quot (- (p width) dw) 2)) (+ (p y) (quot (- (p height) dh) 2))
                         (p x) (p y) (p width) (p height) dw dh)))))

(defn- panel! [fb st w h label hit island box accent fg muted]
  (let [overview (= :overview (:panel st)) entries (choices st)
        [cols rows] (grid st) cap (* cols rows) idx (min (:index st) (max 0 (dec (count entries))))
        start (* cap (quot idx cap)) page (take cap (drop start entries))
        width (min (- w 44) (if overview (* cols 520) 720))
        x (quot (- w width) 2) y (max 22 (min 105 (quot (- h 480) 4)))
        cw (quot (+ width 16) cols) ch (if overview (min 348 (quot (- h y 126) rows)) 46)
        q (:query st)]
    (label x y (- width 95) (if overview "SESSION OVERVIEW" "JUMP TO") 12 accent true)
    (label (+ x width -90) y 92 (str (if (seq entries) (inc idx) 0) "   /   " (count entries)) 12 muted true)
    (island x (+ y 26) width 52)
    (label (+ x 18) (+ y 40) (- width 38)
           (if (seq q) (str q "│") (if overview "Filter sessions…" "Search sessions, apps and projects, or type / for files…"))
           17 (if (seq q) fg muted) false)
    (when (empty? entries)
      (label (+ x 16) (+ y 110) (- width 32) "No matches" 16 muted false))
    (doseq [[i [title sub action]] (map-indexed vector page)]
      (let [ax (+ x (* (mod i cols) cw)) ay (+ y 94 (* (quot i cols) ch))
            act [:choose action] selected (= idx (+ start i))
            tint (if selected accent muted) wide (- cw 16)]
        (if overview
          (let [uid (second action)
                wins (wm/visible-windows (assoc st :current uid :workspace :all))
                n (max 1 (min 3 (count wins))) tw (quot (- wide 22) n)]
            (island ax ay wide (- ch 16))
            (box ax ay wide (- ch 16) 14 (sh/with-alpha accent (cond selected 40 (= act (:hover st)) 22 :else 4)))
            (when selected (box (+ ax 17) ay (- wide 34) 3 1 accent))
            (label (+ ax 17) (+ ay 16) (- wide 110) title 17 fg true)
            (label (+ ax wide -82) (+ ay 19) 74 (if (= uid (:current st)) "CURRENT" (str (count wins) " tiles")) 11 tint true)
            (box (+ ax 12) (+ ay 51) (- wide 24) (- ch 113) 8 0x80071421)
            (when (empty? wins)
              (label (+ ax 26) (+ ay 76) (- wide 58) "Open to resume terminal" 13 muted false))
            (doseq [[j win] (map-indexed vector (take 3 wins))]
              (preview! fb st win (+ ax 14 (* j tw)) (+ ay 54) (- tw 5) (- ch 119)))
            (label (+ ax 17) (+ ay ch -48) (- wide 34) sub 12 tint true)
            (hit ax ay wide (- ch 16) act))
          (do
            (box ax ay wide 43 9 (sh/with-alpha accent (cond selected 47 (= act (:hover st)) 25 :else 9)))
            (label (+ ax 17) (+ ay 11) (- wide 196) title 15 fg true)
            (label (+ ax wide -166) (+ ay 13) 151 sub 12 tint false)
            (hit ax ay wide 43 act)))))
    (label x (min (- h 26) (+ y 102 (* ch (max 1 (inc (quot (max 0 (dec (count page))) cols))))))
           width "Arrows to move     ·     Enter to open     ·     Esc to return" 12 muted false)))

(defn render! [fb st]
  (let [d (or (:density st) 1.0)
        p (fn [n] (px st n))
        w (int (/ (:width st) d)) h (int (/ (:height st) d))
        sw (int (/ (side-width st) d))
        hits (atom [])
        pal (sh/palette (:theme st))
        accent (if (= (:theme st) :night) (get-in st [:config :accent]) (:accent pal))
        fg (:fg pal) muted (:muted pal)
        island (fn [x y width height]
                 (sh/island! fb (p x) (p y) (p width) (p height) (:theme st) (:shader-cfg st)))
        box (fn [x y width height radius fill]
              (ec.gfx/rounded-rect fb (p x) (p y) (p width) (p height) (p radius) fill 0 0
                                   0 0 (:width st) (:height st)))
        label (fn [x y width s sz color bold]
                (when (> width 5)
                  (let [face (if bold "sans-bold" "sans") size (p sz)]
                    (ec.gfx/draw-text-aa fb (p x) (p y) (fit s face size (p width)) color face size
                                         (p x) (p y) (p width) (p (+ sz 7))))))
        hit (fn [x y width height act]
              (swap! hits conj {:x (p x) :y (p y) :w (p width) :h (p height) :action act}))
        button (fn [x y width txt act primary]
                 (let [lit (or primary (= act (:hover st)))]
                   (sh/glow-pill! fb (p x) (p y) (p width) (p 32)
                     {:radius (p 8) :fill (sh/with-alpha accent (if lit 45 13))
                      :border (sh/with-alpha accent (if lit 120 50))}))
                 (label (+ x 11) (+ y 8) (- width 17) txt 12 (if primary accent fg) true)
                 (hit x y width 32 act))
        rows (:sessions st)
        count-visible (max 1 (quot (- h 155) 58))
        cur (active st) wins (wm/visible-windows st)
        apps (get-in st [:config :apps])]
    (if (:panel st)
      (do (panel! fb st w h label hit island box accent fg muted) @hits)
      (do
        (bar! fb st w label hit)
        (when (> sw 0)
          (label 27 74 (- sw 118) "WORK SESSIONS" 11 muted true)
          (label (- sw 86) 74 42 "FIND" 11 accent true)
          (hit 20 64 (- sw 110) 30 [:panel :overview])
          (hit (- sw 90) 64 44 30 [:panel :search])
          (label (- sw 43) 73 40 (str (count rows)) 12 accent true)
          (doseq [[i r] (map-indexed vector (take count-visible (drop (:offset st) rows)))]
            (let [id (get r "id") sel (= id (:current st)) y (+ 95 (* 58 i))
                  act [:session id] n (count (filter #(= id (:owner %)) (vals (:windows st))))]
              (when (or sel (= act (:hover st)))
                (box 17 y (- sw 30) 54 10 (sh/with-alpha accent (if sel 43 21))))
              (when sel (sh/glow-pill! fb (p 17) (p (+ y 11)) (p 3) (p 32)
                          {:radius (p 2) :fill accent :border 0 :glow accent :spread (p 8)}))
              (label 30 (+ y 8) (- sw 78) (get r "name") 14 fg true)
              (label 30 (+ y 30) (- sw 64) (get r "sub") 11 (case (get r "state") "blocked" 0xffffb977 "stuck" 0xffff9784
                                                                "working" (:accent2 pal) "done" accent (if sel accent muted)) false)
              (when (> n 0)
                (label (- sw 43) (+ y 17) 27 (str n) 12 (if sel accent muted) true))
              (hit 17 y (- sw 30) 54 act)))
          ;; Use spare rail space for a focus list. Never displace session rows.
          (let [top (- h 101 (* 38 (count wins)))]
            (when (and (seq wins) (> top (+ 110 (* 58 (count rows)))))
              (label 27 top (- sw 48) "IN THIS SESSION" 11 muted true)
              (doseq [[i win] (map-indexed vector wins)]
                (let [y (+ top 22 (* i 38)) act [:focus (:id win)]
                      active (= (:focused st) (:id win))
                      tint (if active accent muted)]
                  (when (or active (= (:hover st) act))
                    (box 18 y (- sw 32) 33 7 (sh/with-alpha tint 26)))
                  (label 29 (+ y 9) 25 (str (inc i)) 11 tint true)
                  (label 54 (+ y 8) (- sw 81) (or (:title win) (:app-id win)) 12 (if active accent fg) false)
                  (hit 18 y (- sw 32) 33 act)))))
          (button 21 (- h 56) (- sw 38) "+  New session" [:add "new"] false))
        (when (and (empty? wins) (not= :all (:workspace st)))
          (button (+ sw 45) 121 180 "Show all windows" [:ws :all] true))
        (when (and (empty? wins) (= :all (:workspace st)) (> (- w sw) 190))
          (label (+ sw 45) 121 (- w sw 60) (or (:notice st) (if cur "Opening session…" "Start a session")) 20 fg true)
          (button (+ sw 45) 171 160 (if cur "Open pane" "+  New session") [:add (if cur "pane" "new")] true))
        (when (and (:notice st) (seq wins))
          (box (+ sw 30) (- h 62) (- w sw 60) 40 8 0xff492d36)
          (label (+ sw 44) (- h 51) (- w sw 90) (:notice st) 13 fg false))
        (when (:menu? st)
          (let [x (- w 242) live (and cur (not (get cur "orphan")))
                items (concat (when live apps)
                                          (when live [{:label "Session pane" :argv "pane"}])
                                          [{:label "New session" :argv "new"}])]
            (island x 55 230 (+ 14 (* 37 (count items))))
            (doseq [[i app] (map-indexed vector items)]
              (button (+ x 8) (+ 62 (* 37 i)) 214 (:label app) [:add (:argv app)] false))))
        (when (:control? st)
          (let [x (- w 360) a (+ x 15)]
            (island x 55 348 320)
            (label a 72 320 "ENCHANT CONTROL CENTER" 13 accent true)
            (doseq [[i m] (map-indexed vector [:scroll :tile :monocle])]
              (button (+ a (* i 108)) 101 101 (str/upper-case (name m)) [:mode m] (= m (:mode st))))
            (label a 151 310 "SHADERS" 11 muted true)
            (doseq [[i [k title]] (map-indexed vector [[:aurora? "Aurora mesh"] [:glass? "Frosted glass"]
                                                       [:focus-aura? "Focus aura"] [:frozen-fx? "Frozen ice"]
                                                       [:crt? "CRT scanlines"] [:night-fx? "Night warmth"]])]
              (let [on (get-in st [:shader-cfg k])]
                (button (+ a (* 162 (mod i 2))) (+ 173 (* 39 (quot i 2))) 155
                        (str (if on "●  " "○  ") title) [:toggle-shader k] on)))
            (label a 299 315 "LAUNCH IN SESSION" 11 muted true)
            (doseq [[i [title argv]] (map-indexed vector [["Browser" ["@web"]] ["Shell" ["foot"]] ["Top" ["foot" "top"]]])]
              (button (+ a (* i 108)) 323 101 title [:add argv] false))))
        (vec (concat @hits (shell/render-copilot! fb st)))))))
