;; Loomux motion: the pure half of the Work rail's animation.
;;
;; The springs are loom.motion's presets (priv/lib/loom/motion.bl in Enchant),
;; integrated here per frame because a terminal has no compositor to do it.
;; Everything is a function of plain data and a clock, so test/motion_test.ec
;; checks it without a daemon; loom_mux.ec keeps the per-rail state and paints.
;;
;;   - Titles: `think-text` scrambles a session's name while it is being
;;     renamed, `decode-text` locks the new name in left to right.
;;   - Rows: `layout` slides moved items through the list one row at a time
;;     instead of teleporting them; headers stay where they are.
;;   - `blend`/`pulse` tint a row for a moment when its state changes.

(ns stellar.core.motion)

;; ── Springs (loom.motion presets) ────────────────────────────────────────────

(def springs
  {:snappy  {:stiffness 420.0 :damping 32.0}
   :sheet   {:stiffness 260.0 :damping 28.0}
   :ambient {:stiffness  90.0 :damping 18.0}
   :inertia {:stiffness 180.0 :damping 24.0}})

(defn- absf [x] (if (< x 0) (- x) x))

(defn step-spring
  "Symplectic Euler step, as loom.motion/step-spring. `state` is {:x :v}."
  [state target stiffness damping dt]
  (let [x (double (or (:x state) target))
        v (double (or (:v state) 0.0))
        acc (- (* stiffness (- (double target) x)) (* damping v))
        nv (+ v (* acc dt))]
    {:x (+ x (* nv dt)) :v nv}))

(defn settled? [state target]
  (and (< (absf (- (double target) (double (:x state)))) 0.04)
       (< (absf (double (:v state))) 0.3)))

(defn advance
  "Move `state` toward `target` over `dt-ms`, in 8 ms substeps. A frame gap
   counts at most 64 ms, so a slow frame slows the motion instead of jumping.
   Settled states snap onto the target with zero velocity."
  [state target spec dt-ms]
  (let [sp (get springs spec (:sheet springs))
        k (:stiffness sp)
        c (:damping sp)
        s0 (or state {:x (double target) :v 0.0})]
    (loop [s s0 left (min 64 (max 0 dt-ms))]
      (cond
        (settled? s target) {:x (double target) :v 0.0}
        (<= left 0) s
        :else (let [h (min 8 left)]
                (recur (step-spring s target k c (/ h 1000.0)) (- left h)))))))

;; ── Easing and colour ────────────────────────────────────────────────────────

(defn progress
  "0..1 share of `dur` elapsed since `start`."
  [start now dur]
  (if (<= dur 0) 1.0 (min 1.0 (max 0.0 (/ (- now start) (double dur))))))

(defn ease-out [t] (let [u (- 1.0 t)] (- 1.0 (* u u u))))

(defn blend
  "RGB `a` mixed into `b` by `t` (0 = b, 1 = a)."
  [a b t]
  (if (and (vector? a) (vector? b))
    (mapv (fn [x y] (ec.lang.numbers/round (+ (* t x) (* (- 1.0 t) y)))) a b)
    b))

(defn pulse
  "Strength of a state-change tint `elapsed` ms in: up at once, out over `dur`."
  [elapsed dur peak]
  (if (or (< elapsed 0) (>= elapsed dur))
    0.0
    (* peak (- 1.0 (ease-out (/ elapsed (double dur)))))))

;; ── Title scramble / decode (the auto-rename tab effect) ─────────────────────

(def scramble-chars "abcdef0123456789/\\|*+#░▒▓")

(defn- scramble-at [i tick salt]
  (let [n (count scramble-chars)
        idx (mod (+ (* i salt) (* tick (+ salt 6))) n)]
    (subs scramble-chars idx (+ idx 1))))

(defn fit
  "`txt` cut to `width` cells with an ellipsis."
  [txt width]
  (let [t (str (or txt ""))]
    (cond (<= width 0) ""
          (<= (count t) width) t
          (= width 1) (subs t 0 1)
          :else (str (subs t 0 (- width 1)) "…"))))

(defn think-text
  "The name while a new one is being asked for: every third cell churns."
  [name width elapsed]
  (let [base (fit name width)
        n (min width (max 6 (count base)))
        tick (quot (max 0 elapsed) 45)]
    (loop [i 0 acc ""]
      (if (>= i n)
        acc
        (recur (+ i 1)
               (str acc (if (= (mod (+ i tick) 3) 0)
                          (scramble-at i tick 7)
                          (if (< i (count base)) (subs base i (+ i 1)) "·"))))))))

(defn decode-text
  "The new name locking in left to right over `dur` ms, a short band of noise
   at the edge and dots after it."
  [target width elapsed dur]
  (let [t (fit target width)
        n (count t)
        d (max 1 dur)]
    (if (>= elapsed d)
      t
      (let [locked (min n (quot (* (max 0 elapsed) (+ n 1)) d))
            tick (quot (max 0 elapsed) 45)]
        (loop [i 0 acc ""]
          (if (>= i n)
            acc
            (recur (+ i 1)
                   (str acc (cond (< i locked) (subs t i (+ i 1))
                                  (< i (+ locked 4)) (scramble-at i tick 11)
                                  :else "·")))))))))

(defn decode-ms
  "Decode length for a name: longer names take a little longer, within bounds."
  [txt]
  (min 640 (max 280 (* 24 (count (str txt))))))

(defn title-text
  "What a rail title shows at `now`. `anim` is the session's rename animation
   ({:phase :thinking|:decoding ...}); `born` is when the row first appeared."
  [name width anim born now]
  (let [ph (:phase anim)]
    (cond
      (and (= ph :thinking) (< (- now (or (:start anim) now)) 6500))
      (think-text name width (- now (or (:start anim) now)))

      (= ph :decoding)
      (let [tgt (or (:target anim) name)]
        (decode-text tgt width (- now (or (:start anim) now)) (or (:dur anim) (decode-ms tgt))))

      (number? born)
      (decode-text name width (- now born) (decode-ms name))

      :else (fit name width))))

;; ── Row layout ───────────────────────────────────────────────────────────────

(defn blocks-of
  "Group rail rows into blocks: consecutive rows of one item move together and
   are keyed by `(key-fn item)`; headers, blanks and folds are fixed (nil key)."
  [vrows key-fn]
  (loop [rs vrows cur nil acc []]
    (if (empty? rs)
      (if cur (conj acc cur) acc)
      (let [r (first rs)
            item? (and (some? (:idx r)) (some? (:item r)))
            k (when item? (key-fn (:item r)))]
        (cond
          (and item? cur (some? (:key cur)) (= (:idx cur) (:idx r)))
          (recur (rest rs) (update cur :rows conj r) acc)

          :else
          (recur (rest rs)
                 {:key k :idx (when item? (:idx r)) :rows [r]}
                 (if cur (conj acc cur) acc)))))))

(defn layout
  "Animate one frame of a rail. `blocks` is the target order; `prev` maps item
   keys to {:x :v} row positions from the last frame. Moved items spring toward
   their new row and the list is re-packed in order of where things are now,
   so a mover passes its neighbours a row at a time. New keys start in place.
   Returns {:rows :pos :moving? :born [keys new this frame]}."
  [blocks prev dt-ms spec]
  (let [placed (loop [bs blocks top 0 i 0 acc []]
                 (if (empty? bs)
                   acc
                   (let [b (first bs)
                         k (:key b)
                         old (when (some? k) (get prev k))
                         st (when (some? k) (if old (advance old top spec dt-ms) {:x (double top) :v 0.0}))]
                     (recur (rest bs) (+ top (count (:rows b))) (+ i 1)
                            (conj acc (assoc b :top top :i i :st st :new? (and (some? k) (nil? old))))))))
        order (sort-by (fn [b] [(if (:st b) (:x (:st b)) (double (:top b))) (:i b)]) placed)
        keyed (filter #(some? (:key %)) placed)]
    {:rows (vec (mapcat :rows order))
     :pos (reduce (fn [m b] (assoc m (:key b) (:st b))) {} keyed)
     :moving? (boolean (some #(not= (:x (:st %)) (double (:top %))) keyed))
     :born (vec (map :key (filter :new? keyed)))}))

(defn scroll-row
  "Integer scroll offset for an animated scroll position, inside the list."
  [x total body-rows]
  (min (max 0 (- total body-rows)) (max 0 (ec.lang.numbers/round (double x)))))
