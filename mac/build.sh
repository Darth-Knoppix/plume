#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
app=Plume.app/Contents
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
blood build plume.frame --emit staticlib -o "$tmp/libplume.a" --emit-header "$tmp/plume.h"
cargo run --quiet --locked --manifest-path mac/shader/Cargo.toml > "$tmp/Plume.metal"
swiftc -parse-as-library -swift-version 6 -O -target "$(uname -m)-apple-macosx15.0" \
  -import-objc-header "$tmp/plume.h" mac/*.swift "$tmp/libplume.a" -o "$tmp/Plume"
mkdir -p "$app/MacOS" "$app/Resources"
cp mac/Info.plist "$app/"
rm -f "$app/Resources/index.html"
cp blue-noise.r8 "$tmp/Plume.metal" "$app/Resources/"
cp "$tmp/Plume" "$app/MacOS/"
codesign --force --sign - Plume.app
