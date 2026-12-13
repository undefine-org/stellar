#!/usr/bin/env bash
set -euo pipefail

# Build unsigned Loomux.ipa on macOS (GitHub Actions macos-15 OR local Mac node).
# Usage:
#   ENCHANT_REPO=/path/to/enchant ./build-ipa.sh [out.ipa]

DIR="$(cd "$(dirname "$0")" && pwd)"
OUT_IPA="${1:-$DIR/../loom-mux/Loomux.ipa}"
ENCHANT_REPO="${ENCHANT_REPO:-$HOME/code/enchant}"

mkdir -p "$DIR/Libs" "$DIR/Resources"

EXTRA_XCODE_FLAGS=()

# 1. Build libenchant_ios.a for aarch64-apple-ios if ENCHANT_REPO or prebuilt lib is present
if [[ -n "${ENCHANT_REPO:-}" && -d "$ENCHANT_REPO/enchant-native" ]]; then
  echo "[1/4] Building libenchant_ios.a (aarch64-apple-ios)..."
  rustup target add aarch64-apple-ios >/dev/null 2>&1 || true
  (cd "$ENCHANT_REPO/enchant-native" && cargo build --release --lib --target aarch64-apple-ios)
  cp "$ENCHANT_REPO/enchant-native/target/aarch64-apple-ios/release/libenchant_android.a" "$DIR/Libs/libenchant_ios.a"
fi

if [[ -f "$DIR/Libs/libenchant_ios.a" ]]; then
  echo "[1/4] Linking native libenchant_ios.a (ENCHANT_NATIVE_IOS)"
  EXTRA_XCODE_FLAGS+=(
    "SWIFT_OBJC_BRIDGING_HEADER=$DIR/Sources/Loomux-Bridging-Header.h"
    "OTHER_SWIFT_FLAGS=-DENCHANT_NATIVE_IOS"
    "LIBRARY_SEARCH_PATHS=\$(inherited) $DIR/Libs"
    "OTHER_LDFLAGS=\$(inherited) -lenchant_ios"
  )
else
  echo "[1/4] Building thin Swift shell (in-WebView enchant_browser.wasm runtime)"
fi

# 2. Bundle loomux.ecimg if present
ECIMG_SRC="${ECIMG_SRC:-$DIR/../android/assets/loomux.ecimg}"
if [[ -f "$ECIMG_SRC" ]]; then
  cp "$ECIMG_SRC" "$DIR/Resources/loomux.ecimg"
fi

# 3. Generate Xcode project via xcodegen
echo "[2/4] Generating Loomux.xcodeproj..."
(cd "$DIR" && xcodegen generate)

# 4. Build unsigned .app for iphoneos (arm64)
echo "[3/4] Running xcodebuild (iphoneos arm64, unsigned)..."
DERIVED="$DIR/build/DerivedData"
rm -rf "$DIR/build"
xcodebuild \
  -project "$DIR/Loomux.xcodeproj" \
  -scheme Loomux \
  -configuration Release \
  -sdk iphoneos \
  -arch arm64 \
  -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  ${EXTRA_XCODE_FLAGS[@]+"${EXTRA_XCODE_FLAGS[@]}"} \
  build

# 5. Package Payload/Loomux.app -> Loomux.ipa
echo "[4/4] Packaging $OUT_IPA..."
APP_PATH="$DERIVED/Build/Products/Release-iphoneos/Loomux.app"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/Payload"
cp -R "$APP_PATH" "$STAGE/Payload/Loomux.app"
mkdir -p "$(dirname "$OUT_IPA")"
(cd "$STAGE" && zip -qry "$OUT_IPA" Payload)

ls -lh "$OUT_IPA"
echo "[OK] Built unsigned Loomux.ipa (ready for AltStore / SideStore): $OUT_IPA"
