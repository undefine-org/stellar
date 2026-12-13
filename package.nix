{ pkgs, ecExecutable ? null, ecvmSdk ? null, ecwmSource }:
let
  # The `loom-mux desktop` compositor (see loom-mux/desktop.ec).
  loomEcwm = import ./ecwm.nix { inherit pkgs; source = ecwmSource; };
  taskFonts = pkgs.writeText "loom-task-fonts.conf" ''
    <fontconfig>
      <include ignore_missing="yes">/etc/fonts/fonts.conf</include>
      <dir>${pkgs.dejavu_fonts}/share/fonts</dir>
      <cachedir prefix="xdg">fontconfig</cachedir>
    </fontconfig>
  '';
  guestPython = pkgs.python3.withPackages (p: [ p.pygobject3 p.websocket-client ]);
  guestView = pkgs.writeShellApplication {
    name = "loom-guest";
    text = ''
      export GI_TYPELIB_PATH=${with pkgs; lib.makeSearchPath "lib/girepository-1.0" [
        gtk-vnc gtk3 gdk-pixbuf glib.out pango.out harfbuzz at-spi2-core cairo gobject-introspection-unwrapped
      ]}
      exec ${guestPython}/bin/python3 ${./guest_view.py}
    '';
  };
  taskEcvm = builtins.path {
    path = ./src/ecvm_workspace;
    name = "loom-task-ecvm";
    filter = path: _: baseNameOf path != "__pycache__";
  };
  loomMuxSource = pkgs.runCommand "loom-mux-source" { } ''
    mkdir -p "$out"
    cp ${./loom-mux/loom_mux.ec} "$out/loom_mux.ec"
    cp ${./loom-mux/apk-version.json} "$out/apk-version.json"
    # Phone builds are not committed; build them with android/build-apk.sh and
    # ios/build-ipa.sh. The daemon serves them only when they exist.
    ${pkgs.lib.optionalString (builtins.pathExists ./loom-mux/Loomux.apk) ''cp ${./loom-mux/Loomux.apk} "$out/Loomux.apk"''}
    ${pkgs.lib.optionalString (builtins.pathExists ./loom-mux/Loomux.ipa) ''cp ${./loom-mux/Loomux.ipa} "$out/Loomux.ipa"''}

    cp ${./loom-mux/ROSTER.ec.org} "$out/ROSTER.ec.org"
    mkdir -p "$out/stellar/core"
    cp ${./loom-mux/web_ui.ec} "$out/stellar/core/web_ui.ec"
    cp ${./loom-mux/qr.ec} "$out/stellar/core/qr.ec"
    cp ${./loom-mux/tailnet_sync.ec} "$out/stellar/core/tailnet_sync.ec"
    cp ${./loom-mux/work_model.ec} "$out/stellar/core/work_model.ec"
    cp ${./loom-mux/jobs.ec} "$out/stellar/core/jobs.ec"
    cp ${./loom-mux/prism.ec} "$out/stellar/core/prism.ec"
    cp ${./loom-mux/settings.ec} "$out/stellar/core/settings.ec"
    cp ${./loom-mux/execution.ec} "$out/stellar/core/execution.ec"
    cp ${./loom-mux/org_jobs.ec} "$out/stellar/core/org_jobs.ec"
    cp ${./loom-mux/motion.ec} "$out/stellar/core/motion.ec"
    cp ${./loom-mux/rescue.ec} "$out/stellar/core/rescue.ec"
    cp ${./loom-mux/conversation.ec} "$out/stellar/core/conversation.ec"
    cp ${./loom-mux/codex_watch.ec} "$out/stellar/core/codex_watch.ec"
    cp ${./loom-mux/desktop.ec} "$out/stellar/core/desktop.ec"
    cp -r ${./stellar}/. "$out/stellar/"
    cp -r ${./compat}/loom "$out/"
    cp ${./loom-mux/harness.ec} "$out/stellar/core/harness.ec"
  '';
  mkMux = name: desktop: pkgs.writeShellApplication {
    inherit name;
    runtimeInputs = [ pkgs.coreutils pkgs.util-linux pkgs.bash ];
    text = ''
      ec_bin="''${LOOM_TUI_EC:-${if ecExecutable != null then ecExecutable else ""}}"
      if [[ -z "$ec_bin" ]]; then
        ec_bin="$(command -v enchant-native 2>/dev/null || command -v ec 2>/dev/null || true)"
      fi
      if [[ -z "$ec_bin" || ! -x "$ec_bin" ]]; then
        echo "loom-mux: enchant-native executable not found" >&2
        exit 127
      fi
      export LOOM_TUI_EC="$ec_bin"
      unset ENCHANT_CORE_BL
      umask 077
      ${pkgs.lib.optionalString (name == "stellar") ''
        export STELLAR=1 STELLAR_PROFILE=stellar
        export LOOM_MUX_SESSION="''${STELLAR_SESSION:-stellar}"
        # A Stellar invocation from a legacy pane must never control its parent.
        unset LOOM_MUX_SOCKET LOOM_MUX_INIT LOOM_MUX_INIT_CMD LOOM_JOBS_FILE LOOM_JOBS_STATE
        if [[ -n "''${STELLAR_INIT:-}" ]]; then export LOOM_MUX_INIT="$STELLAR_INIT"; fi
        if [[ -n "''${STELLAR_SOCKET:-}" ]]; then export LOOM_MUX_SOCKET="$STELLAR_SOCKET"; fi
        export LOOM_MUX_BIN="$0"
        if [[ "''${1:-}" == --clean ]]; then
          shift
          export STELLAR_CLEAN=1 STELLAR_PROFILE=stellar-clean
          export LOOM_MUX_SESSION=stellar-clean
          export LOOM_MUX_INIT=/dev/null
          unset LOOM_MUX_SOCKET STELLAR_SOCKET LOOM_JOBS_STATE LOOM_JOBS_FILE LOOM_MUX_INIT_CMD LOOM_MUX_WEB_PORT LOOM_MUX_ENDPOINTS TEAM_MACHINE_URL DEEPSEEK_BASE_URL STELLAR_MODEL_URL
          export LOOM_MUX_UNIT_SESSION="" STELLAR_SESSION=stellar-clean
        fi
        if [[ "''${STELLAR_CLEAN:-}" == 1 ]]; then export STELLAR_PROFILE=stellar-clean; fi
        if [[ $# == 0 ]]; then set -- attach; fi
        case "$1" in
          outcome)
            shift
            export PATH=${pkgs.git}/bin:${pkgs.openssh}/bin:${pkgs.rsync}/bin:"$PATH"
            export STELLAR_MODULES=${loomMuxSource}
            ${pkgs.lib.optionalString (ecvmSdk != null) "export STELLAR_ECVM_SDK=\"\${STELLAR_ECVM_SDK:-${ecvmSdk}}\""}
            exec ${pkgs.python3}/bin/python3 ${./tools/outcomes}/main.py "$@"
            ;;
          canvas)
            shift
            export PATH=${pkgs.git}/bin:"$PATH"
            exec ${pkgs.python3}/bin/python3 ${./tools/canvas.py} "$0" ${./tools/canvas.html} "$@"
            ;;
          --version|version) echo "Stellar 0.1.0"; exit 0 ;;
          tour)
            shift
            exec ${pkgs.bash}/bin/bash ${./tools/tour.sh} "$0" ${./research/2612-stellar-together.ec.org} ${./examples/tour/meeting.ec.org} "$@"
            ;;
          -h|--help|help)
            echo "Stellar   [--clean] [tour | attach [ID] | daemon | ls | stop ID | tabs | new-tab | rescue | doctor | init-config | reload-init | canvas | outcome | prism | settings | jobs | setup | shutdown]"
            exit 0 ;;
        esac
      ''}
      export LOOMUX_ECVM="''${LOOMUX_ECVM:-${taskEcvm}}"
      ${pkgs.lib.optionalString (ecvmSdk != null) "export STELLAR_ECVM_SDK=\"\${STELLAR_ECVM_SDK:-${ecvmSdk}}\""}
      export LOOMUX_APK_PATH="''${LOOMUX_APK_PATH:-${loomMuxSource}/Loomux.apk}"
      export LOOMUX_APK_VERSION_PATH="''${LOOMUX_APK_VERSION_PATH:-${loomMuxSource}/apk-version.json}"
      export LOOMUX_IPA_PATH="''${LOOMUX_IPA_PATH:-${loomMuxSource}/Loomux.ipa}"

      export LOOMUX_LIBGHOSTTY_VT="''${LOOMUX_LIBGHOSTTY_VT:-${pkgs.libghostty-vt}/lib/libghostty-vt.so}"
      export LOOM_MUX_BIN="$0"
      ${if desktop then ''
      ${pkgs.lib.optionalString (builtins.pathExists ./loom-mux/enchant_browser.wasm) ''export LOOMUX_WASM_PATH="''${LOOMUX_WASM_PATH:-${./loom-mux/enchant_browser.wasm}}"''}
      ${pkgs.lib.optionalString (builtins.pathExists ./loom-mux/loomux.ecimg) ''export LOOMUX_ECIMG_PATH="''${LOOMUX_ECIMG_PATH:-${./loom-mux/loomux.ecimg}}"''}
      export LOOMUX_TASK_WINDOWS=1
      export LOOMUX_ECWM="''${LOOMUX_ECWM:-${loomEcwm}/bin/loom-ecwm}"
      export LOOMUX_DESKTOP_TERMINAL="''${LOOMUX_DESKTOP_TERMINAL:-${pkgs.foot}/bin/foot}"
      export ENCHANT_FONT_SANS="''${ENCHANT_FONT_SANS:-${pkgs.dejavu_fonts}/share/fonts/truetype/DejaVuSans.ttf}"
      export ENCHANT_FONT_SANS_BOLD="''${ENCHANT_FONT_SANS_BOLD:-${pkgs.dejavu_fonts}/share/fonts/truetype/DejaVuSans-Bold.ttf}"
      if [[ "''${1:-}" == desktop ]]; then
        shift
        if [[ "''${1:-}" != rail ]]; then
          export LOOMUX_ECWM="${loomEcwm}/bin/loom-ecwm"
          export FONTCONFIG_FILE=${taskFonts}
          export LOOMUX_ECVM=${taskEcvm}
          export LOOMUX_GUEST_VIEW=${guestView}/bin/loom-guest
          exec ${pkgs.python3}/bin/python3 ${./task_desktop.py} "$@"
        fi
        shift
        export LOOMUX_TASK_WINDOWS=0
        set -- desktop "$@"
      fi
      '' else ''
      if [[ "''${1:-}" == desktop ]]; then
        echo "Use the stellar-desktop package for desktop support." >&2
        exit 2
      fi
      ''}
      exec "$ec_bin" --cold -p ${loomMuxSource} run ${loomMuxSource}/loom_mux.ec -- "$@"
    '';
  };
  loomMux = mkMux "loom-mux" true;
  stellar = mkMux "stellar" false;
  workspace = pkgs.writeShellApplication {
    name = "loom-workspace";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      opt_out="$HOME/.config/loom-workspace/no-auto-attach"
      focus_work=0
      reload=0
      theme="dark"
      if [[ "''${LOOM_TUI_THEME:-}" == light ]]; then
        theme="light"
      fi
      while [[ $# -gt 0 ]]; do
        case "$1" in
          -h|--help)
            cat <<'EOF'
Usage: loom-workspace [--attach|--work] [--upgrade] [SESSION_NAME]
       loom-workspace --plain
       loom-workspace --disable-default | --enable-default

The latest terminal to attach takes over the workspace and sets its size.
  --attach            Resume the currently focused tab (the default)
  --work              Focus the Work tab (Inbox, Sessions, Projects, Team)
  --upgrade           Reload the workspace service before attaching

Bypass on a single SSH login:
  ssh -t work bash
  LOOM_NO_WORKSPACE=1 ssh -o SendEnv=LOOM_NO_WORKSPACE work
  ssh -t work 'LOOM_NO_WORKSPACE=1 exec bash -l'
EOF
            exit 0 ;;
          --disable-default)
            mkdir -p "$(dirname "$opt_out")"
            : > "$opt_out"
            echo "Disabled default Loom Workspace attach on SSH login ($opt_out)."
            exit 0 ;;
          --enable-default)
            rm -f -- "$opt_out"
            echo "Enabled default Loom Workspace attach on SSH login."
            exit 0 ;;
          --plain)
            export LOOM_NO_WORKSPACE=1
            exec "''${SHELL:-/run/current-system/sw/bin/bash}" -l ;;
          --attach)
            shift ;;
          --work)
            focus_work=1
            shift ;;
          --upgrade)
            reload=1
            shift ;;
          --no-rollover)
            shift ;;
          --)
            shift
            break ;;
          -*)
            printf 'loom-workspace: unknown option %s\n' "$1" >&2
            exit 2 ;;
          *)
            break ;;
        esac
      done
      if [[ "$#" -gt 1 ]]; then
        echo "loom-workspace: expected one session name" >&2
        exit 2
      fi
      session="''${1:-''${LOOM_MUX_SESSION:-loom}}"
      export LOOMUX_LIBGHOSTTY_VT="''${LOOMUX_LIBGHOSTTY_VT:-${pkgs.libghostty-vt}/lib/libghostty-vt.so}"
      export LOOM_MUX_SESSION="$session"
      if [[ "$reload" -eq 1 ]]; then
        systemctl --user reload loom-mux.service
      fi
      mux_args=(attach --session "$session" --theme "$theme")
      if [[ "$focus_work" -eq 1 ]]; then
        mux_args+=(--work)
      fi
      exec ${loomMux}/bin/loom-mux "''${mux_args[@]}"
    '';
  };
  loomCli = pkgs.writeShellApplication {
    name = "loom";
    runtimeInputs = [ pkgs.python3 ];
    text = ''
      export LOOM_MUX_BIN="''${LOOM_MUX_BIN:-${loomMux}/bin/loom-mux}"
      export LOOMUX_LIBGHOSTTY_VT="''${LOOMUX_LIBGHOSTTY_VT:-${pkgs.libghostty-vt}/lib/libghostty-vt.so}"
      exec ${pkgs.python3}/bin/python3 ${./loom-cli.py} "$@"
    '';
  };
in {
  default = workspace;
  inherit stellar;
  stellar-desktop = mkMux "stellar" true;
  stellar-ecvm = pkgs.runCommand "stellar-ecvm" {} ''
    cp -r ${taskEcvm} "$out"
  '';
  loom-mux = loomMux;
  cli = loomCli;
}
