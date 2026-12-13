{
  description = "Stellar: a terminal multiplexer, Work rail and phone companion for coding agents, written in Enchant";
  inputs = {
    # Same nixpkgs as the workstation that deploys Loomux (libghostty-vt, foot).
    nixpkgs.url = "github:NixOS/nixpkgs/6510408d147d8c5e6d76043e899e9251756f6a75";
    # Native ECVM SDK, descriptor recovery and current namespaces.
    enchant = {
      url = "github:enchant-lang/enchant/ac10a16e8b6381a0dcfef35c56793108effa4a33";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # ecwm, the Wayland compositor behind `loom-mux desktop`, is pinned separately.
    enchant-ecwm = { url = "github:enchant-lang/enchant/5400a6e8df03c6ca3fc6ba269bdeffe0f4e139ef"; flake = false; };
  };
  outputs = { self, nixpkgs, enchant, enchant-ecwm }: let
    system = "x86_64-linux";
    pkgs = nixpkgs.legacyPackages.${system};
    ecwmSource = import ./nix/enchant-source.nix { inherit pkgs; src = enchant-ecwm; name = "enchant-ecwm-src"; };
    enchant-native = enchant.packages.${system}.enchant;
    loom = import ./package.nix {
      inherit pkgs ecwmSource;
      ecvmSdk = builtins.path { path = enchant + "/packages/ecvm"; name = "enchant-ecvm"; };
      ecExecutable = "${enchant-native}/bin/enchant-native";
    };
  in {
    packages.${system} = {
      inherit enchant-native;
      enchant-sdk = pkgs.runCommand "enchant-sdk" {} ''ln -s ${enchant} "$out"'';
      loom-mux = loom.loom-mux;
      loom-workspace = loom.default;
      loom = loom.cli;
      inherit (loom) stellar stellar-desktop stellar-ecvm;
      default = loom.stellar;
    };
    devShells.${system}.default = pkgs.mkShell {
      packages = [ enchant-native pkgs.python3 pkgs.nodejs pkgs.git pkgs.jq pkgs.util-linux pkgs.libghostty-vt ];
      LOOM_TUI_EC = "${enchant-native}/bin/enchant-native";
      LOOMUX_LIBGHOSTTY_VT = "${pkgs.libghostty-vt}/lib/libghostty-vt.so";
    };
  };
}
