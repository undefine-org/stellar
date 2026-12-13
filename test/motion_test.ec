;; Loomux motion — pure unit suite (no daemon, no terminal).
;;
;; Run with:
;;   test/run-motion.sh

(ns stellar.test.motion-suite
  (:require [stellar.core.motion :as mo]))

(def *passed* (atom 0))
(def *failed* (atom 0))

(defn check! [ok? label]
  (if ok?
    (swap! *passed* + 1)
    (do (swap! *failed* + 1)
        (println (str "  [FAIL] " label)))))

(defn spring-tests! []
  (let [s (loop [s {:x 0.0 :v 0.0} n 0]
            (if (>= n 40) s (recur (mo/advance s 6 :sheet 25) (+ n 1))))]
    (check! (= s {:x 6.0 :v 0.0}) "a spring settles exactly on its target within a second"))
  (let [frames (loop [s {:x 0.0 :v 0.0} n 0]
                 (if (or (= (:x s) 6.0) (>= n 100)) n (recur (mo/advance s 6 :sheet 25) (+ n 1))))]
    (check! (and (> frames 5) (< frames 25)) (str "a six-row move takes a few hundred ms, not a frame (" frames " frames)")))
  (let [a (mo/advance {:x 0.0 :v 0.0} 6 :sheet 64)
        b (mo/advance {:x 0.0 :v 0.0} 6 :sheet 5000)]
    (check! (= a b) "a long frame gap counts as 64 ms, so nothing jumps"))
  (let [peak (loop [s {:x 0.0 :v 0.0} n 0 hi 0.0]
               (if (>= n 60) hi (let [s2 (mo/advance s 6 :sheet 16)] (recur s2 (+ n 1) (max hi (:x s2))))))]
    (check! (< peak 6.5) "overshoot stays under half a row")))

(defn text-tests! []
  (check! (= "hello" (mo/decode-text "hello" 22 999 480)) "decode ends on the name")
  (check! (= 5 (count (mo/decode-text "hello" 22 100 480))) "decode keeps the name's width")
  (check! (= "·" (subs (mo/decode-text "hello" 22 0 480) 4 5)) "decode starts as noise then dots")
  (check! (= "he" (subs (mo/decode-text "hello" 22 240 480) 0 2)) "decode locks from the left")
  (check! (= "a long sess…" (mo/decode-text "a long session name" 12 9999 480)) "decode fits the rail width")
  (check! (= 6 (count (mo/think-text "ab" 22 300))) "thinking pads a short name to six cells")
  (check! (not= (mo/think-text "rename me" 22 0) (mo/think-text "rename me" 22 45)) "thinking churns every tick")
  (check! (= "rename me" (mo/title-text "rename me" 22 {:phase :thinking :start 0} nil 7000)) "thinking gives up after 6.5 s")
  (check! (= "old" (mo/title-text "old" 22 nil nil 10)) "no animation shows the name")
  (check! (= "new" (mo/title-text "old" 22 {:phase :decoding :target "new" :start 0 :dur 300} nil 400)) "decoding shows its target")
  (check! (= "·" (subs (mo/title-text "fresh" 22 nil 1000 1000) 4 5)) "a new row decodes in"))

(defn rows [& specs]
  ;; [:hdr] or [:item idx key]; items take two rows
  (vec (mapcat (fn [[k i key]]
                 (if (= k :hdr)
                   [{:kind :hdr :label (str i)}]
                   [{:kind :item-1 :idx i :item {:k key}} {:kind :item-2 :idx i :item {:k key}}]))
               specs)))

(defn keys-of [rs] (vec (map #(get-in % [:item :k] (:label %)) (filter #(not= (:kind %) :item-2) rs))))

(defn layout-tests! []
  (let [bs (mo/blocks-of (rows [:hdr "A"] [:item 0 "x"] [:item 1 "y"]) :k)]
    (check! (= [nil "x" "y"] (mapv :key bs)) "items group into keyed blocks, headers stay fixed")
    (check! (= [1 2 2] (mapv #(count (:rows %)) bs)) "an item's rows move together"))
  ;; first frame: everything new, nothing moves
  (let [r0 (mo/layout (mo/blocks-of (rows [:hdr "A"] [:item 0 "x"] [:item 1 "y"] [:item 2 "z"]) :k) {} 25 :sheet)]
    (check! (not (:moving? r0)) "the first frame is still")
    (check! (= ["x" "y" "z"] (:born r0)) "the first frame reports every key as new")
    ;; z jumps to the top: it should pass y, then x, never teleport
    (let [target (mo/blocks-of (rows [:hdr "A"] [:item 0 "z"] [:item 1 "x"] [:item 2 "y"]) :k)
          frames (loop [pos (:pos r0) n 0 seen []]
                   (let [r (mo/layout target pos 25 :sheet)
                         seen2 (conj seen (keys-of (:rows r)))]
                     (if (or (not (:moving? r)) (>= n 60)) seen2 (recur (:pos r) (+ n 1) seen2))))]
      (check! (> (count frames) 3) "a reorder animates over several frames")
      (check! (= ["A" "z" "x" "y"] (last frames)) "the reorder lands on the target order")
      (check! (some #(= ["A" "x" "z" "y"] %) frames) "the mover passes its neighbours one at a time")
      (check! (every? #(= 7 (+ (count %) 3)) frames) "no frame drops or duplicates a row")
      (check! (every? #(= "A" (first %)) frames) "headers hold their place")))
  (let [r (mo/layout (mo/blocks-of (rows [:item 0 "x"] [:item 1 "w"]) :k) {"x" {:x 0.0 :v 0.0}} 25 :sheet)]
    (check! (= ["w"] (:born r)) "a key seen before is not new"))
  (check! (= 0 (mo/scroll-row -0.4 30 10)) "scroll never goes above the list")
  (check! (= 20 (mo/scroll-row 25.0 30 10)) "scroll never goes past the end")
  (check! (= 4 (mo/scroll-row 3.6 30 10)) "scroll rounds to a row"))

(defn colour-tests! []
  (check! (= [10 20 30] (mo/blend [10 20 30] [200 200 200] 1.0)) "blend 1 is the tint")
  (check! (= [200 200 200] (mo/blend [10 20 30] [200 200 200] 0.0)) "blend 0 is the base")
  (check! (= 0.0 (mo/pulse 900 900 0.4)) "a pulse ends")
  (check! (> (mo/pulse 0 900 0.4) (mo/pulse 300 900 0.4)) "a pulse fades"))

(spring-tests!)
(text-tests!)
(layout-tests!)
(colour-tests!)
(println (str "motion: " @*passed* " passed, " @*failed* " failed"))
(when (> @*failed* 0) (ec.sys/exit 1))
