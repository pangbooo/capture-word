#!/bin/bash
set -euo pipefail

architecture="$1"
destination="$2"
app_dir="$(cd "$(dirname "$0")" && pwd)"
cache="$app_dir/.build/video-tools"
version=9.1
archive="$cache/ffmpeg-$version.tar.xz"
digest=1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433
source_url="https://ffmpeg.org/releases/ffmpeg-$version.tar.xz"
mkdir -p "$cache" "$destination/licenses/FFmpeg"
stage="$(mktemp -d "$cache/ffmpeg-stage.XXXXXX")"
trap 'rm -rf "$stage"' EXIT

if ! { [ -f "$archive" ] && printf '%s  %s\n' "$digest" "$archive" | shasum -a 256 -c -s; }; then
    curl --fail --silent --show-error --location --retry 2 --max-time 120 "$source_url" -o "$stage/download"
    printf '%s  %s\n' "$digest" "$stage/download" | shasum -a 256 -c
    mv "$stage/download" "$archive"
fi

configure=(
    "--cc=clang -arch $architecture"
    "--extra-cflags=-mmacosx-version-min=13.0"
    "--extra-ldflags=-mmacosx-version-min=13.0"
    --disable-autodetect --enable-securetransport --enable-zlib
    --disable-gpl --disable-nonfree --disable-version3
    --disable-debug --disable-doc --disable-ffplay --disable-x86asm
    --disable-encoders --enable-encoder=pcm_s16le,webvtt
)
{
    printf '%s\n' "$digest"
    clang --version
    printf '%s\n' "${configure[@]}"
} > "$stage/config"
build_key="$(shasum -a 256 "$stage/config" | cut -d ' ' -f 1)"
compiled="$cache/ffmpeg-$build_key"
if [ ! -x "$compiled/ffmpeg" ] || [ ! -x "$compiled/ffprobe" ]; then
    tar -xf "$archive" -C "$stage"
    (
        cd "$stage/ffmpeg-$version"
        ./configure "${configure[@]}" > "$stage/configure.log" || { cat "$stage/configure.log"; exit 1; }
        make -j "$(getconf _NPROCESSORS_ONLN)" ffmpeg ffprobe > "$stage/make.log" 2>&1 || {
            tail -80 "$stage/make.log"
            exit 1
        }
    )
    mkdir "$stage/bin"
    install -m 755 "$stage/ffmpeg-$version/ffmpeg" "$stage/ffmpeg-$version/ffprobe" "$stage/bin/"
    mv -n "$stage/bin" "$compiled"
fi
install -m 755 "$compiled/ffmpeg" "$compiled/ffprobe" "$destination/"
notices="$destination/licenses/FFmpeg"
cp "$archive" "$notices/"
tar -xf "$archive" -C "$notices" --strip-components 1 "ffmpeg-$version/COPYING.LGPLv2.1" "ffmpeg-$version/LICENSE.md"
{
    printf 'FFmpeg %s\n%s\n\n' "$version" "$source_url"
    printf 'Build command:\n./configure'
    printf ' %q' "${configure[@]}"
    printf '\nmake ffmpeg ffprobe\n'
} > "$notices/Build.txt"
