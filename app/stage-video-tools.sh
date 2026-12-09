#!/bin/bash
set -euo pipefail

architecture="$1"
destination="$2"
app_dir="$(cd "$(dirname "$0")" && pwd)"
cache="$app_dir/.build/video-tools"
mkdir -p "$cache" "$destination/licenses"

case "$architecture" in
    arm64)
        python_arch=aarch64
        python_digest=84822e190b61355cb221ae0f376a29e386f0017e908876914c6bc0a15886b45a
        ;;
    x86_64)
        python_arch=x86_64
        python_digest=6680a3d717b40d522eb4b5bc3ee564b12d78e1b9dfb4a04630d8f158640aa1d0
        ;;
    *) echo "Unsupported video tools architecture: $architecture" >&2; exit 1 ;;
esac

stage="$(mktemp -d "$cache/stage.XXXXXX")"
trap 'rm -rf "$stage"' EXIT

fetch() {
    local url="$1" file="$2" digest="$3"
    if [ -f "$file" ] && printf '%s  %s\n' "$digest" "$file" | shasum -a 256 -c -s; then
        return
    fi
    curl --fail --silent --show-error --location --retry 2 --max-time 120 "$url" -o "$stage/download"
    printf '%s  %s\n' "$digest" "$stage/download" | shasum -a 256 -c
    mv "$stage/download" "$file"
}

yt_version=2026.12.06
yt_archive="$cache/yt-dlp-$yt_version.pyz"
python_release=20261208
python_version=3.13.18
python_archive="$cache/cpython-$python_version-$python_release-$python_arch.tar.gz"
python_notices="$cache/python-build-standalone-$python_release.tar.gz"
qjs_version=2026-06-04
qjs_archive="$cache/quickjs-$qjs_version.tar.xz"
fetch "https://github.com/yt-dlp/yt-dlp/releases/download/$yt_version/yt-dlp" "$yt_archive" \
    72dc239eb5d7706361f166198753981d5353ef2d44672d0a5034a57ce595b26d
fetch "https://github.com/astral-sh/python-build-standalone/releases/download/$python_release/cpython-$python_version%2B$python_release-$python_arch-apple-darwin-install_only_stripped.tar.gz" \
    "$python_archive" "$python_digest"
fetch "https://codeload.github.com/astral-sh/python-build-standalone/tar.gz/refs/tags/$python_release" "$python_notices" \
    df174a06a9da64fe59bcb9429210990916b530fbc38f6abbdec74fd7fa4378b0
fetch "https://bellard.org/quickjs/quickjs-$qjs_version.tar.xz" "$qjs_archive" \
    b376e839b322978313d929fd20663b11ba58b75df5a46c126dd19ea2fa70ad2a

cp "$yt_archive" "$destination/yt-dlp.pyz"
tar -xzf "$python_archive" -C "$stage"
mv "$stage/python" "$destination/python"
mkdir "$destination/licenses/Python"
tar -xzf "$python_notices" -C "$destination/licenses/Python" --strip-components 1 \
    "python-build-standalone-$python_release/LICENSE*"
tar -xf "$qjs_archive" -C "$stage"
MACOSX_DEPLOYMENT_TARGET=13.0 arch "-$architecture" make -s -C "$stage/quickjs-$qjs_version" -j 4 qjs
install -m 755 "$stage/quickjs-$qjs_version/qjs" "$destination/qjs"
cp "$stage/quickjs-$qjs_version/LICENSE" "$destination/licenses/QuickJS.txt"
for license in LICENSE THIRD_PARTY_LICENSES.txt; do
    if [ ! -f "$cache/yt-dlp-$yt_version-$license" ]; then
        curl --fail --silent --show-error --location --retry 2 --max-time 45 \
            "https://raw.githubusercontent.com/yt-dlp/yt-dlp/$yt_version/$license" -o "$stage/license"
        mv "$stage/license" "$cache/yt-dlp-$yt_version-$license"
    fi
    cp "$cache/yt-dlp-$yt_version-$license" "$destination/licenses/yt-dlp-$license"
done
cat > "$destination/licenses/Sources.txt" <<EOF
yt-dlp $yt_version (including yt-dlp-ejs)
https://github.com/yt-dlp/yt-dlp/releases/tag/$yt_version

CPython $python_version (standalone runtime; see bundled Python notices)
https://github.com/astral-sh/python-build-standalone/releases/tag/$python_release
https://www.python.org/downloads/release/python-31318/

QuickJS $qjs_version
https://bellard.org/quickjs/quickjs-$qjs_version.tar.xz
EOF
