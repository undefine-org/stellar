{ pkgs, src }:
# Builds zero-external-crate `enchant-native` AND precompiles the entire
# Enchant OS suite (`ecinit`, `ecctl`, `ectop`, `ecps`) into ECIMG003 images
# at build time for millisecond startup.
let
  inherit (pkgs) lib;
  fs = lib.fileset;
  source = if builtins.isPath src then fs.toSource {
    root = src;
    fileset = fs.unions [
      (fs.difference (src + "/enchant-native") (fs.maybeMissing (src + "/enchant-native/target")))
      (src + "/native/datom_datalog")
      (src + "/native/datom_vector")
      (fs.difference (src + "/priv") (fs.maybeMissing (src + "/priv/native")))
    ];
  } else src;
in pkgs.stdenv.mkDerivation {
  pname = "enchant-native-ecinit";
  version = "0.2.0";
  src = source;
  nativeBuildInputs = [ pkgs.cargo pkgs.rustc ];

  buildPhase = ''
    runHook preBuild
    export HOME="$TMPDIR" CARGO_HOME="$TMPDIR/cargo"
    cd enchant-native
    cargo build --release --offline --frozen --bin enchant-native

    BIN="./target/release/enchant-native"
    PRIV="../priv"
    CORE="$PRIV/boot/core.bl"
    INIT="./init"
    mkdir -p "$TMPDIR/ecimg"

    $BIN image "$INIT/ecinit.ec" -I "$INIT" -I "$PRIV/compat" -I "$PRIV/lib" -I "$PRIV/std" --core="$CORE" --keep-repl -o "$TMPDIR/ecimg/ecinit.ecimg"
    $BIN image "$INIT/ecctl.ec"  -I "$INIT" -I "$PRIV/compat" -I "$PRIV/lib" -I "$PRIV/std" --core="$CORE" --keep-repl -o "$TMPDIR/ecimg/ecctl.ecimg"
    $BIN image "$INIT/ectop.ec"  -I "$INIT" -I "$PRIV/compat" -I "$PRIV/lib" -I "$PRIV/std" --core="$CORE" --keep-repl -o "$TMPDIR/ecimg/ectop.ecimg"
    $BIN image "$INIT/ecps.ec"   -I "$INIT" -I "$PRIV/compat" -I "$PRIV/lib" -I "$PRIV/std" --core="$CORE" --keep-repl -o "$TMPDIR/ecimg/ecps.ecimg"
    $BIN image "$INIT/ecwm.ec"   -I "$INIT" -I "$PRIV/compat" -I "$PRIV/lib" -I "$PRIV/std" --core="$CORE" --keep-repl -o "$TMPDIR/ecimg/ecwm.ecimg"
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 target/release/enchant-native "$out/bin/enchant-native"
    mkdir -p "$out/share/enchant-native" "$out/share/ecinit"
    cp -r ../priv "$out/share/enchant-native/priv"
    cp -r init "$out/share/ecinit/src"
    install -Dm644 "$TMPDIR/ecimg/ecinit.ecimg" "$out/share/ecinit/ecinit.ecimg"
    install -Dm644 "$TMPDIR/ecimg/ecctl.ecimg"  "$out/share/ecinit/ecctl.ecimg"
    install -Dm644 "$TMPDIR/ecimg/ectop.ecimg"  "$out/share/ecinit/ectop.ecimg"
    install -Dm644 "$TMPDIR/ecimg/ecps.ecimg"   "$out/share/ecinit/ecps.ecimg"
    install -Dm644 "$TMPDIR/ecimg/ecwm.ecimg"   "$out/share/ecinit/ecwm.ecimg"
    runHook postInstall
  '';

  doCheck = false;
}
