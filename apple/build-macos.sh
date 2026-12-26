#!/bin/sh
set -eu
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm "$tmp/gdextension_interface.h"; rmdir "$tmp"' EXIT
(cd "$tmp" && "${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}" --headless --dump-gdextension-interface)
xcrun --sdk macosx clang++ -dynamiclib -std=c++17 -fobjc-arc -arch arm64 -arch x86_64 \
  -mmacosx-version-min=12.0 -I"$tmp" -framework Cocoa -framework WebKit \
  ipo_webview.mm -o macos/libipo.dylib
