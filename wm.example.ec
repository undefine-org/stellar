;; Loom reads this Enchant data form on attach and on:
;;   loom-mux desktop reload
;; App arguments run directly in the selected session directory.
{:sidebar {:width 268 :open true}
 :mod :super
 ;; Enable with a host escape binding such as Niri Mod+Escape.
 :capture-shortcuts false
 :theme :night
 :shaders {:aurora? true :glass? true :focus-aura? true :crt? false}
 :font-size 11
 :column-width 0.49
 :accent 0xff70e1c4
 ;; Mod+P opens a project. Each entry can also be an absolute path to a data file.
 :projects [{:name "Workbench" :directory "~" :layout "scroll"
             :apps [["foot" "-T" "Processes" "top"]]}]
 :apps [{:label "Browser"   :argv ["@web"]}
        {:label "Shell"     :argv ["foot" "-T" "Shell"]}
        {:label "Editor"    :argv ["foot" "-T" "Editor" "vim" "."]}
        {:label "Processes" :argv ["foot" "-T" "Processes" "top"]}]}
