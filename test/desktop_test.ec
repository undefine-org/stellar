;; Loomux desktop — unit suite for the pure decisions (no systemd, no ecwm).
;;
;; Run with:
;;   test/run-desktop.sh

(ns stellar.test.desktop-suite
  (:require [stellar.core.desktop :as d]))

(def *passed* (atom 0))
(def *failed* (atom 0))

(defn check! [ok? label]
  (if ok?
    (swap! *passed* + 1)
    (do (swap! *failed* + 1)
        (println (str "  [FAIL] " label)))))

(defn path-tests! []
  (check! (= "/run/user/1000/wayland-1" (d/display-path "/run/user/1000" "wayland-1"))
          "display names live in the runtime dir")
  (check! (= "/tmp/w.sock" (d/display-path "/run/user/1000" "/tmp/w.sock"))
          "absolute displays are kept")
  (check! (= "/run/user/1000/loom-ecwm.sock" (d/control-path "/run/user/1000"))
          "control socket in the private runtime dir")
  (check! (= {"WAYLAND_DISPLAY" "wayland-loom" "XDG_RUNTIME_DIR" "/run/user/7"} (d/pane-env "/run/user/7"))
          "panes export the desktop display"))

(defn host-tests! []
  (check! (= "wayland-0" (d/host-display [] "wayland-0")) "waypipe's display is the host")
  (check! (= "wayland-9" (d/host-display ["--display" "wayland-9"] "wayland-0")) "--display wins")
  (check! (nil? (d/host-display [] "wayland-loom")) "never attach the desktop to itself")
  (check! (nil? (d/host-display [] nil)) "no display, no host")
  (check! (nil? (d/host-display ["--display"] nil)) "--display without a value"))

(defn unit-tests! []
  (let [argv (d/unit-argv "/bin/ecwm" "/run/user/1000")]
    (check! (= "systemd-run" (first argv)) "transient user unit")
    (check! (= "/bin/ecwm" (last argv)) "runs ecwm")
    (check! (some #{"--setenv=ECWM_VNC_PORT=off"} argv) "unauthenticated RFB stays off")
    (check! (some #{"--setenv=ECWM_WS_PORT=off"} argv) "unauthenticated Delta-WS stays off")
    (check! (some #{"--setenv=WAYLAND_DISPLAY=wayland-loom"} argv) "serves wayland-loom")
    (check! (some #{"--setenv=ECWM_SOCKET=/run/user/1000/loom-ecwm.sock"} argv) "control socket path"))
  (let [argv (d/unit-argv "/bin/ecwm" "/run/user/1000" {"B" "2" "A" "1"})]
    (check! (= ["--setenv=A=1" "--setenv=B=2" "/bin/ecwm"] (vec (take-last 3 argv))) "extra env, sorted, before ecwm")))

(defn loom-env-tests! []
  (check! (nil? (d/loom-env nil)) "no daemon, a bare desktop")
  (check! (nil? (d/loom-env {:socket ""})) "no socket, a bare desktop")
  (let [e (d/loom-env {:socket "/run/user/1/loom-mux/w.sock" :session "w" :loom-bin "/bin/loom-mux" :terminal "/bin/foot"})]
    (check! (= "/run/user/1/loom-mux/w.sock" (get e "ECWM_LOOM_SOCKET")) "ecwm reads the rail from the daemon")
    (check! (= "/run/user/1/loom-mux/w.sock" (get e "LOOM_MUX_SOCKET")) "the stage attaches to the same daemon")
    (check! (= "/bin/foot --app-id=loom-stage /bin/loom-mux attach --session w --stage" (get e "ECWM_LOOM_STAGE"))
            "the stage window is a terminal attached as a stage client")
    (check! (= "/bin/loom-mux desktop run" (get e "ECWM_LAUNCH")) "ecwm opens programs as desktop units")))

(defn reply-tests! []
  (let [r (d/parse-reply "{:attached true, :path \"/run/user/1000/wayland-0\", :width 1280, :height 800, :windows 2}")]
    (check! (true? (get r :attached)) "attached flag")
    (check! (= 2 (get r :windows)) "window count"))
  (check! (nil? (d/parse-reply "Err: boom")) "errors are not status")
  (check! (nil? (d/parse-reply nil)) "no reply"))

(defn launch-tests! []
  (let [argv (d/launch-argv "/run/user/1000" ["firefox" "it's"] "/home/o/my dir" "/bin")]
    (check! (= ["systemd-run" "--user"] (vec (take 2 argv))) "each program is its own user unit")
    (check! (some #{"--slice=loom-desktop.slice"} argv) "grouped in the desktop slice")
    (check! (some #{"--working-directory=/home/o/my dir"} argv) "opens in the pane's folder")
    (check! (some #{"--setenv=WAYLAND_DISPLAY=wayland-loom"} argv) "on the desktop display")
    (check! (= ["--" "firefox" "it's"] (vec (take-last 3 argv))) "argv passed verbatim"))
  (check! (not (some #{"--working-directory="} (d/launch-argv "/r" ["x"] "" ""))) "no folder, no flag"))

(path-tests!)
(loom-env-tests!)
(host-tests!)
(unit-tests!)
(reply-tests!)
(launch-tests!)
(println (str "desktop: " @*passed* " passed, " @*failed* " failed"))
(when (> @*failed* 0) (ec.sys/exit 1))
