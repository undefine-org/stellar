# One Loom window on Wayland

```sh
waypipe ssh work loom-mux desktop
```

On Interface, press **Super+Space** or launch **Loom on Work** from the app menu. The shortcut starts Waypipe on the first press, then alternates between the fullscreen workspace and the previous local window. The launcher reuses an existing Loom viewer. **Super+Escape** toggles Niri shortcut handling while Loom is focused.

The [Interface files](interface/) mirror the laptop installation. The Niri config includes `custom/loom.kdl` after the DMS files. Its window rule targets Loom workspace IDs. Its non-inhibitable lock, volume, mute and brightness bindings stay local in all applications. The launcher lives in Niri's scripts directory and is linked from `~/.local/bin/loom-work`. The desktop entry and icon are installed under `~/.local/share`.

The window manager draws the session list inside the same Waypipe window as the tiles. Each Loom tab is a session. Select a row to see its terminals and apps. Each session remembers its focused window and layout. **New session** creates a shell. The TUI keeps its own selection.

[Sidebar open at 2×](../evidence/loom-desktop/workspace-2x.png) · [Sidebar retracted at 2×](../evidence/loom-desktop/collapsed-2x.png)

| Action | Shortcut |
| --- | --- |
| Session overview | Mod+Tab or click Work Sessions |
| Search sessions, windows, apps and layouts | Mod+P or click Find |
| Search tracked files in this session | Mod+P then / |
| Hide or show **✦ LOOM** | Mod+B |
| Change session | Mod+Up / Down |
| Open **+ Apps** | Mod+Enter |
| Move between columns | Mod+Left / Right |
| Cycle column width | Mod+W |
| Maximize the focused tile or restore its layout | Mod+F |
| Open a browser window | Mod+Shift+W |
| Toggle the compositor REPL | Mod+/ |

Mod defaults to Super. Work has `:capture-shortcuts true` in `wm.ec`. With this enabled, Loom requests the host's Wayland shortcut inhibitor for its surface. Super+H/L moves between tiles, Super+J/K changes sessions and Super+R cycles widths. The host can decline the request. To keep local shortcuts, set `:capture-shortcuts false` and choose `:mod :alt`, then run `loom-mux desktop reload`. The mouse controls work with either binding.

The Delta bar filters the current session by application type and resource use. Click **ALL** to restore all windows. Use **WIDE** to cycle widths, the theme name to cycle Night, Dusk and Day, and **CTL** to change layouts or toggle shaders. The rail shows a clickable window list when there is room.

[Shader controls in Dusk](../evidence/loom-desktop/controls-2x.png) · [Browser menu inside a tile](../evidence/loom-desktop/browser-menu-2x.png)

## Find a task

[Session overview](../evidence/loom-desktop/overview-2x.png) shows the first three main window buffers per session, including the last submitted buffer of background clients. Type to filter, use arrows or Tab to move, then press Enter. Escape returns to your previous session. A dot indicates unread activity in the mux. Agent names and activity come from the daemon, including Working, Needs input, Stuck and Done.

[Find](../evidence/loom-desktop/search-2x.png) can focus a window in another session. Type `/` followed by part of a filename to open a tracked file in Vim. The list uses the first 5,000 printable paths returned by `git ls-files` below the session folder. The palette uses US physical key positions.

## Open a project

Add a `:projects` vector to the top-level map in `wm.ec`. Each entry can be a map or the absolute path of a trusted Enchant data file containing that map. Run `loom-mux desktop reload`, then find the project by name in Mod+P.

```clojure
:projects [{:name "Workbench"
            :directory "~/code"
            :layout "scroll"
            :command ["codex"]
            :apps [["foot" "-T" "Shell"]]}]
```

The optional command runs in a real mux pane shared with the TUI. Omit it for a shell. Layout can be `"tile"`, `"scroll"` or `"monocle"`. Each app is an argument vector. Use `["@web"]` for Chromium or `["@vm" "ecvm.ec" "galculator"]` for a guest. Only register configurations you trust. Loom reads them on reload and starts the programs when you choose the project. Reopening an existing project reuses its live session. Choosing the project entry when its desktop is empty relaunches its configured apps.

## Browse inside a session

Click **+ WEB** or select **Browser** from **+ APPS**. Chromium runs on Work as a native Wayland client. Use Ctrl+T for a tab or Ctrl+N for a separate tile. The tabs belong to Chromium. Loom manages its windows. The shared desktop stores separate Chromium profiles under `$XDG_DATA_HOME/loom-mux/profiles` (default `~/.local/share/loom-mux/profiles`). A project uses its name, directory and mux identity to recover the same profile across launches. Ordinary sessions use their task ID. Opening an existing profile without a URL requests Chromium session restoration. Browser data stays on Work until removed. To open a particular site in an active workspace, use `loom-mux desktop run p2 chromium https://example.org` on Work. Replace `p2` with your pane ID.

Closing the Waypipe window parks the workspace on Work. Run the same command to return. If a shell exits, its remaining windows stay under **Apps only**. To end the entire workspace and its GUI apps, run `loom-mux desktop stop` on Work. Loom PTYs survive.

## Configure the window manager on Work

Edit `~/.config/loom-mux/wm.ec` using [the example](wm.example.ec). Loom reads an Enchant data form when you attach or run `loom-mux desktop reload`. Invalid settings leave the last valid configuration in place.

```clojure
{:sidebar {:open false :width 260}
 :mod :super
 :capture-shortcuts true
 :theme :night
 :shaders {:aurora? true :glass? true :focus-aura? true :crt? false}
 :column-width 0.55
 :font-size 12
 :accent 0xff70e1c4
 :apps [{:label "Browser" :argv ["@web"]}
        {:label "Editor" :argv ["foot" "-T" "Editor" "vim" "."]}
        {:label "Monitor" :argv ["foot" "-T" "Monitor" "top"]}]}
```

Sidebar width uses logical pixels. Column width is a fraction of the available area. The accent uses ARGB. Apps run only when selected, with literal arguments and the session folder as their working directory. Use Wayland apps installed on Work. Programs that reuse an existing process may route windows to that process.

The compositor draws at the host pixel resolution, including fractional scales. Nested Wayland apps receive the nearest integer output scale. Use `loom-mux desktop status` to see the buffer size and scale. Existing third-party apps may need reopening after a scale change. With an older daemon or an attached TUI, shell dimensions can stay fixed. Use **+ Apps** or **desktop run** to launch GUI programs into the shared workspace.

```sh
ssh work loom-mux desktop list
ssh work loom-mux desktop run p2 foot -T Editor vim .
ssh work loom-mux desktop reload
```

## Separate windows

`waypipe ssh work loom-mux desktop picker` opens the separate-window picker. Use `waypipe ssh work loom-mux desktop attach p1 p2` for two specific sessions. This mode has its own **+ Apps** menu configured with a JSON object mapping names to argument arrays in `~/.config/loom-mux/apps.json`. Use `loom-mux desktop stop p1` to stop a separate desktop. The original shared desktop remains available under `desktop rail`.

## Optional Build VM

The packaged VM launcher displays the guest through GTK-VNC in a Wayland tile. In the shared workspace, run this on Work with a trusted configuration in the session folder.

```sh
loom-mux desktop vm p1 ecvm.ec galculator
```

Paths are relative to the session folder. Use `PACKAGE=EXECUTABLE` where names differ. This stages the configuration and tracked files under its directory on the SSH host selected by `STELLAR_ECVM_HOST` via the ecvm workspace client. Review tracked files for secrets first. The launcher runs the configured command and services in a labwc guest, then opens the live display in Loom. A single requested app gets the whole guest display. Multiple apps in one invocation share one guest column. Launch separate VMs for independent tiles. Closing the viewer ends the temporary Build session. Parking the outer window keeps it alive.

[Build app inside Loom](../evidence/loom-desktop/guest-2x.png)

## Validation

Run `test/run-task-desktop.sh /absolute/path/to/bin/stellar` with the packaged binary and sway, swaymsg, grim, waypipe, wtype, git, vim and Python 3 on PATH. Set `LOOM_TEST_CHROMIUM=1` with Chromium on PATH to exercise isolated browser profiles and focus restoration. Set `LOOM_TEST_ECVM=1` to run the checked-in Orbit example on Build with Galculator. The test creates its own daemon and headless output and uses the user systemd manager. It checks the sidebar, session switching, app ownership and config reload over Waypipe at 1×, 1.5× and 2×. It also exercises simultaneous TUI and GUI clients, stale input rejection, keyboard input, process continuity after reconnect, desktop shutdown and the GUI-only case.

[Two task windows with a Build guest and Vim](../evidence/loom-desktop/sessions.png)
