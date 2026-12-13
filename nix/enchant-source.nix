{ pkgs, src, name }:
# The subset of github.com/enchant-lang/enchant that enchant-native and ecwm are
# built from: enchant-native/, native/datom_{datalog,vector}/ and priv/ (minus
# priv/native). Identical in content to the store snapshots the workstation pins.
pkgs.runCommand name { } ''
  mkdir -p "$out/native"
  cp -r ${src}/enchant-native "$out/enchant-native"
  cp -r ${src}/native/datom_datalog ${src}/native/datom_vector "$out/native/"
  cp -r ${src}/priv "$out/priv"
  chmod -R u+w "$out"
  rm -rf "$out/priv/native" "$out/enchant-native/target"
''
