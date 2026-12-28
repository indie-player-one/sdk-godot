#!/bin/sh
# Add the IPO adapter to a standard single-DEX Godot Android export template.
set -eu
: "${ANDROID_HOME:?Set ANDROID_HOME to the Android SDK directory}"
: "${JAVA_HOME:?Set JAVA_HOME to the JDK directory}"
test "$#" = 2 || { echo "Usage: $0 input.apk output.apk" >&2; exit 1; }
test ! -e "$2" || { echo "Output already exists" >&2; exit 1; }
tools="$ANDROID_HOME/build-tools/${BUILD_TOOLS:-36.0.0}"
android="$ANDROID_HOME/platforms/${ANDROID_PLATFORM:-android-36}/android.jar"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
if unzip -Z1 "$1" | grep -qx classes2.dex; then
    echo "Expected a single-DEX template" >&2
    exit 1
fi
"$JAVA_HOME/bin/javac" --release 8 -classpath "$android" -d "$tmp" "$(dirname "$0")/IpoLogin.java"
"$tools/d8" --min-api 24 --lib "$android" --output "$tmp" "$tmp"/com/indieplayerone/*.class
mv "$tmp/classes.dex" "$tmp/classes2.dex"
cp "$1" "$tmp/template.apk"
zip -qj "$tmp/template.apk" "$tmp/classes2.dex"
cp "$tmp/template.apk" "$2"
