(ns stellar.core.qr
  "Pure-Enchant ISO/IEC 18004 QR Code encoder (Version 3-L & 4-L, Byte mode)
   rendered as crisp UTF-8 half-block terminal art for instant phone scanning.")

;; GF(256) with primitive polynomial 0x11d (x^8 + x^4 + x^3 + x^2 + 1)
(defn gf-mul [a b]
  (loop [x a y b acc 0]
    (if (= y 0)
      acc
      (let [acc2 (if (= (bit-and y 1) 1) (bit-xor acc x) acc)
            x2 (bit-shift-left x 1)
            x3 (if (>= x2 256) (bit-xor x2 0x11d) x2)]
        (recur x3 (bit-shift-right y 1) acc2)))))

(defn gf-pow2 [n]
  (loop [i 0 v 1]
    (if (>= i n) v
      (let [v2 (bit-shift-left v 1)]
        (recur (+ i 1) (if (>= v2 256) (bit-xor v2 0x11d) v2))))))

(defn poly-mul [p q]
  (let [res-len (- (+ (count p) (count q)) 1)
        init (vec (repeat res-len 0))]
    (loop [i 0 acc init]
      (if (>= i (count p))
        acc
        (let [pi (nth p i)
              acc2 (loop [j 0 a acc]
                     (if (>= j (count q))
                       a
                       (let [idx (+ i j)
                             cur (nth a idx)]
                         (recur (+ j 1) (assoc a idx (bit-xor cur (gf-mul pi (nth q j))))))))]
          (recur (+ i 1) acc2))))))

(defn rs-generator [ec-len]
  (loop [i 0 g [1]]
    (if (>= i ec-len)
      g
      (recur (+ i 1) (poly-mul g [1 (gf-pow2 i)])))))

(defn rs-encode [data ec-len]
  (let [gen (rs-generator ec-len)
        buf (vec (concat data (repeat ec-len 0)))
        n (count data)]
    (loop [i 0 b buf]
      (if (>= i n)
        (vec (drop n b))
        (let [coef (nth b i)]
          (if (= coef 0)
            (recur (+ i 1) b)
            (let [b2 (loop [j 0 cur b]
                       (if (>= j (count gen))
                         cur
                         (let [idx (+ i j)]
                           (recur (+ j 1) (assoc cur idx (bit-xor (nth cur idx) (gf-mul (nth gen j) coef)))))))]
              (recur (+ i 1) b2))))))))

(defn push-bits [bits val nbits]
  (loop [i (- nbits 1) acc bits]
    (if (< i 0)
      acc
      (recur (- i 1) (conj acc (bit-and (bit-shift-right val i) 1))))))

(defn str->bytes [s]
  (vec (ec.data.bytes/to-list s)))

(defn encode-data-codewords [text data-cap]
  (let [bytes (str->bytes text)
        bits0 (-> []
                  (push-bits 4 4)             ;; Mode 0100 = Byte
                  (push-bits (count bytes) 8)) ;; 8-bit char count (V1-V9)
        bits1 (reduce (fn [acc b] (push-bits acc b 8)) bits0 bytes)
        max-bits (* data-cap 8)
        term-len (min 4 (- max-bits (count bits1)))
        bits2 (push-bits bits1 0 term-len)
        rem8 (mod (count bits2) 8)
        bits3 (if (> rem8 0) (push-bits bits2 0 (- 8 rem8)) bits2)
        cw0 (loop [i 0 acc []]
              (if (>= i (count bits3))
                acc
                (let [b (+ (* (nth bits3 i) 128)
                           (* (nth bits3 (+ i 1)) 64)
                           (* (nth bits3 (+ i 2)) 32)
                           (* (nth bits3 (+ i 3)) 16)
                           (* (nth bits3 (+ i 4)) 8)
                           (* (nth bits3 (+ i 5)) 4)
                           (* (nth bits3 (+ i 6)) 2)
                           (nth bits3 (+ i 7)))]
                  (recur (+ i 8) (conj acc b)))))]
    (loop [acc cw0 toggle true]
      (if (>= (count acc) data-cap)
        (vec (take data-cap acc))
        (recur (conj acc (if toggle 0xec 0x11)) (not toggle))))))

(defn set-mod [grid sz r c val]
  (if (and (>= r 0) (< r sz) (>= c 0) (< c sz))
    (assoc grid (+ (* r sz) c) val)
    grid))

(defn get-mod [grid sz r c]
  (nth grid (+ (* r sz) c)))

(defn place-finder [grid func sz top left]
  (loop [dr -1 g grid f func]
    (if (> dr 7)
      [g f]
      (let [[g2 f2]
            (loop [dc -1 gg g ff f]
              (if (> dc 7)
                [gg ff]
                (let [r (+ top dr) c (+ left dc)]
                  (if (and (>= r 0) (< r sz) (>= c 0) (< c sz))
                    (let [in7 (and (>= dr 0) (<= dr 6) (>= dc 0) (<= dc 6))
                          dark (and in7
                                    (or (= dr 0) (= dr 6) (= dc 0) (= dc 6)
                                        (and (>= dr 2) (<= dr 4) (>= dc 2) (<= dc 4))))]
                      (recur (+ dc 1)
                             (set-mod gg sz r c (if dark 1 0))
                             (set-mod ff sz r c 1)))
                    (recur (+ dc 1) gg ff)))))]
        (recur (+ dr 1) g2 f2)))))

(defn place-alignment [grid func sz cr cc]
  (loop [dr -2 g grid f func]
    (if (> dr 2)
      [g f]
      (let [[g2 f2]
            (loop [dc -2 gg g ff f]
              (if (> dc 2)
                [gg ff]
                (let [r (+ cr dr) c (+ cc dc)
                      dark (or (= dr -2) (= dr 2) (= dc -2) (= dc 2)
                               (and (= dr 0) (= dc 0)))]
                  (recur (+ dc 1)
                         (set-mod gg sz r c (if dark 1 0))
                         (set-mod ff sz r c 1)))))]
        (recur (+ dr 1) g2 f2)))))

(defn place-timing-and-dark [grid func sz]
  (let [[g1 f1]
        (loop [i 8 g grid f func]
          (if (>= i (- sz 8))
            [g f]
            (let [dark (if (= (mod i 2) 0) 1 0)
                  g2 (-> g (set-mod sz 6 i dark) (set-mod sz i 6 dark))
                  f2 (-> f (set-mod sz 6 i 1) (set-mod sz i 6 1))]
              (recur (+ i 1) g2 f2))))
        ;; Dark module at (sz - 8, 8)
        g2 (set-mod g1 sz (- sz 8) 8 1)
        f2 (set-mod f1 sz (- sz 8) 8 1)]
    [g2 f2]))

(defn reserve-format-areas [func sz]
  (let [f1 (loop [i 0 f func]
             (if (> i 8) f
               (recur (+ i 1) (-> f (set-mod sz 8 i 1) (set-mod sz i 8 1)))))
        f2 (loop [i 0 f f1]
             (if (>= i 8) f
               (recur (+ i 1) (-> f (set-mod sz 8 (- sz 1 i) 1) (set-mod sz (- sz 1 i) 8 1)))))]
    f2))

(defn write-format-bits [grid sz fmt-bits]
  ;; fmt-bits is 15-bit int; bit 14 is MSB (index 0), bit 0 is LSB (index 14)
  (let [b (fn [i] (bit-and (bit-shift-right fmt-bits (- 14 i)) 1))
        ;; Top-left around finder: cols 0..5, 7, 8 on row 8; rows 7, 5..0 on col 8
        tl-coords [[8 0] [8 1] [8 2] [8 3] [8 4] [8 5] [8 7] [8 8]
                   [7 8] [5 8] [4 8] [3 8] [2 8] [1 8] [0 8]]
        ;; Split across bottom-left (col 8, bottom-up) and top-right (row 8, left-to-right)
        sp-coords [[(- sz 1) 8] [(- sz 2) 8] [(- sz 3) 8] [(- sz 4) 8]
                   [(- sz 5) 8] [(- sz 6) 8] [(- sz 7) 8]
                   [8 (- sz 8)] [8 (- sz 7)] [8 (- sz 6)] [8 (- sz 5)]
                   [8 (- sz 4)] [8 (- sz 3)] [8 (- sz 2)] [8 (- sz 1)]]
        g1 (loop [i 0 g grid]
             (if (>= i 15) g
               (let [[r c] (nth tl-coords i)]
                 (recur (+ i 1) (set-mod g sz r c (b i))))))
        g2 (loop [i 0 g g1]
             (if (>= i 15) g
               (let [[r c] (nth sp-coords i)]
                 (recur (+ i 1) (set-mod g sz r c (b i))))))]
    g2))

(defn place-data-bits [grid func sz bit-vec]
  (let [total-bits (count bit-vec)]
    (loop [col (- sz 1) upward true bi 0 g grid]
      (if (< col 0)
        g
        (let [col2 (if (= col 6) 5 col)]
          (let [[bi2 g2]
                (loop [step 0 cur-bi bi cur-g g]
                  (if (>= step sz)
                    [cur-bi cur-g]
                    (let [row (if upward (- (- sz 1) step) step)
                          [bi-a g-a]
                          (if (= (get-mod func sz row col2) 0)
                            (let [raw (if (< cur-bi total-bits) (nth bit-vec cur-bi) 0)
                                  ;; Mask 0: (row + col) mod 2 == 0
                                  masked (if (= (mod (+ row col2) 2) 0) (bit-xor raw 1) raw)]
                              [(+ cur-bi 1) (set-mod cur-g sz row col2 masked)])
                            [cur-bi cur-g])
                          c-left (- col2 1)
                          [bi-b g-b]
                          (if (and (>= c-left 0) (= (get-mod func sz row c-left) 0))
                            (let [raw (if (< bi-a total-bits) (nth bit-vec bi-a) 0)
                                  masked (if (= (mod (+ row c-left) 2) 0) (bit-xor raw 1) raw)]
                              [(+ bi-a 1) (set-mod g-a sz row c-left masked)])
                            [bi-a g-a])]
                      (recur (+ step 1) bi-b g-b))))]
            (recur (- col2 2) (not upward) bi2 g2)))))))

(defn encode-matrix [text]
  (let [n (count text)
        ;; V3-L (29x29, 53 bytes max) or V4-L (33x33, 78 bytes max)
        [sz data-cap ec-len align-pos] (if (<= n 53) [29 55 15 22] [33 80 20 26])
        data-cw (encode-data-codewords text data-cap)
        ec-cw (rs-encode data-cw ec-len)
        all-cw (concat data-cw ec-cw)
        bit-vec (reduce (fn [acc b] (push-bits acc b 8)) [] all-cw)
        grid0 (vec (repeat (* sz sz) 0))
        func0 (vec (repeat (* sz sz) 0))
        [g1 f1] (place-finder grid0 func0 sz 0 0)
        [g2 f2] (place-finder g1 f1 sz 0 (- sz 7))
        [g3 f3] (place-finder g2 f2 sz (- sz 7) 0)
        [g4 f4] (place-alignment g3 f3 sz align-pos align-pos)
        [g5 f5] (place-timing-and-dark g4 f4 sz)
        f6 (reserve-format-areas f5 sz)
        g6 (place-data-bits g5 f6 sz bit-vec)
        ;; Format info for ECC-L (01) + Mask 0 (000) = 0x77C4 (111011111000100)
        g7 (write-format-bits g6 sz 0x77c4)]
    {:size sz :grid g7}))

(defn render-lines
  "Render QR code as crisp UTF-8 half-block lines with 2-module quiet zone.
   Uses bright white background + black modules so phone cameras lock instantly."
  [text]
  (let [{:keys [size grid]} (encode-matrix text)
        q 2
        total (+ size (* 2 q))
        at (fn [r c]
             (let [mr (- r q) mc (- c q)]
               (if (and (>= mr 0) (< mr size) (>= mc 0) (< mc size))
                 (get-mod grid size mr mc)
                 0)))]
    (loop [r 0 lines []]
      (if (>= r total)
        lines
        (let [line (loop [c 0 acc "\u001b[30;107m"]
                     (if (>= c total)
                       (str acc "\u001b[0m")
                       (let [top (at r c)
                             bot (if (< (+ r 1) total) (at (+ r 1) c) 0)
                             ch (cond
                                  (and (= top 1) (= bot 1)) "█"
                                  (and (= top 1) (= bot 0)) "▀"
                                  (and (= top 0) (= bot 1)) "▄"
                                  :else " ")]
                         (recur (+ c 1) (str acc ch)))))]
          (recur (+ r 2) (conj lines line)))))))
