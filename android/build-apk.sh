#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
BUMP=0
OUT_APK=""
RUNTIME_APK=""
for arg in "$@"; do
  case "$arg" in
    --runtime-apk=*) RUNTIME_APK="${arg#*=}" ;;
    --bump) BUMP=1 ;;
    *) OUT_APK="$arg" ;;
  esac
done
OUT_APK="${OUT_APK:-$DIR/../loom-mux/Loomux.apk}"

if [[ "$BUMP" -eq 1 ]]; then
  python3 - "$DIR/AndroidManifest.xml" <<'PY'
import re, sys
p = sys.argv[1]
txt = open(p).read()
m = re.search(r'android:versionCode="(\d+)"', txt)
if not m:
    raise SystemExit("versionCode not found")
vc = int(m.group(1)) + 1
txt = re.sub(r'android:versionCode="\d+"', f'android:versionCode="{vc}"', txt, count=1)
open(p, "w").write(txt)
print(f"[bump] AndroidManifest.xml versionCode -> {vc}")
PY
fi

if [[ -n ${ANDROID_HOME:-} && -n ${JAVA_HOME:-} ]]; then
  BT_DIR="$ANDROID_HOME/build-tools/35.0.0"
  PLAT_JAR="$ANDROID_HOME/platforms/android-35/android.jar"
else
JDK_DIR="$(ls -d /nix/store/*-openjdk-17* 2>/dev/null | grep -v '\.drv$' | head -n 1)"
BT_DIR=""
for version in 35.0.0 34.0.0; do
  for dir in /nix/store/*-android-sdk-build-tools-"$version"/libexec/android-sdk/build-tools/"$version"; do
    if [[ -x "$dir/aapt2" ]]; then BT_DIR="$dir"; break 2; fi
  done
done
PLAT_JAR="$(ls -d /nix/store/*-android-sdk-platforms-35 2>/dev/null | grep -v '\.drv$' | head -n 1)/libexec/android-sdk/platforms/android-35/android.jar"

  export JAVA_HOME="$JDK_DIR/lib/openjdk"
fi

ENCHANT_REPO="${ENCHANT_REPO:-$HOME/code/enchant}"  # a checkout of github.com/enchant-lang/enchant
SO_ARM64="$ENCHANT_REPO/enchant-native/target/aarch64-linux-android/release/libenchant_android.so"
SO_X86="$ENCHANT_REPO/enchant-native/target/x86_64-linux-android/release/libenchant_android.so"
EC_BIN="${LOOM_TUI_EC:-$HOME/.local/bin/enchant-native}"

if [[ ! -x "$JAVA_HOME/bin/javac" || ! -x "$BT_DIR/aapt2" || ! -f "$PLAT_JAR" ]]; then
  echo "ERROR: Android SDK / JDK 17 not found in /nix/store" >&2
  exit 1
fi

export PATH="$JAVA_HOME/bin:$BT_DIR:$PATH"

# 0. Compile on-device Enchant ECIMG003 image (with --keep-repl)
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/assets"
if [[ -d "$DIR/assets" ]]; then cp -r "$DIR/assets/." "$WORK/assets/"; fi
if [[ -z "$RUNTIME_APK" && -x "$EC_BIN" && -f "$ENCHANT_REPO/priv/boot/core.bl" ]]; then
  "$EC_BIN" image build "$DIR/loomux_android.ec" \
    --core="${STELLAR_ANDROID_CORE:-$ENCHANT_REPO/priv/boot/core.bl}" \
    -o "$WORK/assets/loomux.ecimg" \
    --keep-repl
fi

mkdir -p "$WORK/gen" "$WORK/obj" "$WORK/dex" "$WORK/res_flat"

# 1. Compile XML resources
aapt2 compile --dir "$DIR/res" -o "$WORK/res_flat/res.zip"

# 2. Link resources & assets + generate R.java
aapt2 link \
  -o "$WORK/unsigned.apk" \
  -I "$PLAT_JAR" \
  --manifest "$DIR/AndroidManifest.xml" \
  -A "$WORK/assets" \
  --java "$WORK/gen" \
  "$WORK/res_flat/res.zip"

# 3. Compile Java sources (org.ora.loomux + io.beamlisp.android)
javac -g:none -source 8 -target 8 -Xlint:-options \
  -classpath "$PLAT_JAR" \
  -d "$WORK/obj" \
  "$WORK/gen/org/ora/loomux/R.java" \
  "$DIR/src/io/beamlisp/android/BlBridge.java" \
  "$DIR/src/io/beamlisp/android/EnchantHost.java" \
  "$DIR/src/org/ora/loomux/ApkFileProvider.java" \
  "$DIR/src/org/ora/loomux/LoomuxReplyReceiver.java" \
  "$DIR/src/org/ora/loomux/LoomuxNotifyService.java" \
  "$DIR/src/org/ora/loomux/LoomuxWidgetProvider.java" \
  "$DIR/src/org/ora/loomux/LoomuxVoiceTileService.java" \
  "$DIR/src/org/ora/loomux/LoomuxOverlayService.java" \
  "$DIR/src/org/ora/loomux/MainActivity.java"

# 4. Convert .class -> classes.dex
CLASS_FILES=()
while IFS= read -r -d '' f; do CLASS_FILES+=("$f"); done < <(find "$WORK/obj" -name '*.class' -print0)
d8 --min-api 26 --lib "$PLAT_JAR" --output "$WORK/dex" "${CLASS_FILES[@]}"

# 5. Add classes.dex and native libenchant_android.so (uncompressed for direct mmap)
python3 - "$WORK/unsigned.apk" "$WORK/dex/classes.dex" "$SO_ARM64" "$SO_X86" "$RUNTIME_APK" <<'PY'
import os, sys, zipfile
apk, dex, so_arm64, so_x86, runtime = sys.argv[1:]
with zipfile.ZipFile(apk, "a") as z:
    z.write(dex, "classes.dex", compress_type=zipfile.ZIP_DEFLATED)
    if runtime:
        # Keep the shipped VM and image together for Java-only updates.
        with zipfile.ZipFile(runtime) as old:
            if z.read("assets/loomux.ecimg") != old.read("assets/loomux.ecimg"):
                raise SystemExit("On-device image differs from the selected runtime APK")
            for arch in ("arm64-v8a", "x86_64"):
                name = "lib/" + arch + "/libenchant_android.so"
                z.writestr(name, old.read(name), compress_type=zipfile.ZIP_STORED)
    elif os.path.isfile(so_arm64):
        z.write(so_arm64, "lib/arm64-v8a/libenchant_android.so", compress_type=zipfile.ZIP_STORED)
    if not runtime and os.path.isfile(so_x86):
        z.write(so_x86, "lib/x86_64/libenchant_android.so", compress_type=zipfile.ZIP_STORED)
PY

# 6. Align APK (-p aligns uncompressed .so libraries on page boundaries)
zipalign -p -f 4 "$WORK/unsigned.apk" "$WORK/aligned.apk"

# 7. Sign with persistent keystore so future updates install in-place
KS_DIR="$HOME/.local/share/loom-mux"
mkdir -p "$KS_DIR"
KS="$KS_DIR/loomux-release.keystore"
if [[ ! -f "$KS" ]]; then
  keytool -genkeypair -v -keystore "$KS" -alias loomux \
    -keyalg RSA -keysize 2048 -validity 10000 \
    -storepass loomux-local -keypass loomux-local \
    -dname "CN=Loomux, O=ORA, C=MA" >/dev/null 2>&1
fi

apksigner sign \
  --ks "$KS" \
  --ks-key-alias loomux \
  --ks-pass pass:loomux-local \
  --key-pass pass:loomux-local \
  --out "$OUT_APK" \
  "$WORK/aligned.apk"

apksigner verify --verbose "$OUT_APK" >/dev/null

# 8. Emit apk-version.json alongside Loomux.apk for in-app self-update checks
VER_JSON="$(dirname "$OUT_APK")/apk-version.json"
python3 - "$DIR/AndroidManifest.xml" "$OUT_APK" "$VER_JSON" <<'PY'
import datetime, hashlib, json, os, re, sys
manifest_p, apk_p, out_p = sys.argv[1:4]
mtxt = open(manifest_p).read()
vc = int(re.search(r'android:versionCode="(\d+)"', mtxt).group(1))
vn = re.search(r'android:versionName="([^"]+)"', mtxt).group(1)
data = open(apk_p, "rb").read()
meta = {
    "versionCode": vc,
    "versionName": vn,
    "sha256": hashlib.sha256(data).hexdigest(),
    "size": len(data),
    "builtAt": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
}
with open(out_p, "w") as f:
    json.dump(meta, f, indent=2)
    f.write("\n")
print(f"[OK] Wrote {out_p}: v{vn} (code {vc}, {len(data)} bytes)")
PY

ls -lh "$OUT_APK"
echo "[OK] Android signature verified: $OUT_APK"
if [[ -z "$RUNTIME_APK" && ! -f "$SO_ARM64" ]]; then
  echo "WebView build only. Optional ARM64 Enchant runtime absent."
fi
