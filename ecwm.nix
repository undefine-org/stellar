{ pkgs, source }:
# ecwm for the Loomux desktop (`loom-mux desktop`): Enchant's Wayland compositor
# with host-display output and the loom sidebar. Source: enchant-lang/enchant
# main at 5400a6e8d ("ecwm: the Wayland Delta bar, natively: glowing islands, hover
# pills, CRT"); the files ecwm is built from are
# enchant-native + native/datom_* + priv/.
# `source` is github:enchant-lang/enchant at that revision, see flake.nix.
let
  suite = (import ./ecinit/package.nix { inherit pkgs; src = source; }).overrideAttrs {
    patches = [ ./ecwm-preview.patch ];
  };
  # Add scaled shared-memory blits to the pinned runtime for the overview.
  image = pkgs.runCommand "loom-task-ecwm.ecimg" {} ''
    cp -r ${source}/enchant-native/init init
    chmod -R u+w init
    patch -d init -p1 < ${./ecwm-task.patch}
    cp ${./workspace.ec} init/ecwm/workspace.ec
    mkdir -p init/ec/ui
    cp ${source}/priv/std/ec/ui/wayland_client.ec init/ec/ui/wayland_client.ec
    patch -d init -p1 < ${./ecwm-scale.patch}
    # Use a private namespace so the runtime cannot resolve the unpatched
    # standard library client before our damage-aware HiDPI version.
    sed 's/ec.ui.wayland-client/ecwm.output/g' init/ec/ui/wayland_client.ec > init/ecwm/output.ec
    priv=${source}/priv
    ${suite}/bin/enchant-native image init/ecwm.ec -I init -I "$priv/compat" -I "$priv/lib" -I "$priv/std" \
      --core="$priv/boot/core.bl" --keep-repl -o "$out"
  '';
in pkgs.writeShellApplication {
  name = "loom-ecwm";
  text = ''
    exec ${suite}/bin/enchant-native exec-image ${image} \
      '(apply ecwm/main *command-line-args*)' -- "$@"
  '';
}
