#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
commit=$(git rev-parse --verify HEAD)
name=stellar-${commit:0:12}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
git archive --format=tar --prefix="$name/" "$commit" | gzip -n >"$tmp/$name.tar.gz"
tar -xzf "$tmp/$name.tar.gz" -C "$tmp"
(
  cd "$tmp/$name"
  test -s LICENSE && grep -Fq 'EPL-2.0' NOTICE.md && grep -Fq 'Eclipse Public License - v 2.0' LICENSE
  if find . -type f \( -name '*.ecimg' -o -name '*.wasm' -o -name '*.apk' -o -name '*.ipa' -o -name '*.pem' -o -name '.env' \) -print -quit | grep -q .; then
    echo "Unexpected binary or private file in source archive" >&2
    exit 1
  fi
  binary=$(nix build --no-link --print-out-paths "path:$PWD#stellar")
  python3 test/release.py "$binary/bin/stellar"
  bash test/tour.sh "$binary/bin/stellar"
)
mkdir -p dist
mv "$tmp/$name.tar.gz" dist/
(cd dist && sha256sum "$name.tar.gz" | tee "$name.tar.gz.sha256")
