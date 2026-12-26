#!/usr/bin/env bash
# Build the APK we hand to other people.
#
# One arm64 APK, deliberately: the default fat APK carries THREE copies
# of the Flutter engine (arm64 + armeabi-v7a + x86_64 ≈ 58 MB of the
# 60 MB). Every real phone is arm64; x86_64 exists only for emulators.
# The arm64 APK is ~11 MB, less than a fifth of that to send over WeChat:
# app/build.gradle.kts compresses its libraries too.
#
# --target-platform android-arm64, not --split-per-abi: Flutter gives a
# split APK the versionCode 2000 + the build number, which then never
# upgrades to or from the Play build or the GitHub release APK (release.yml
# builds this same way). app/build.gradle.kts drops the plugins' libraries
# for the other ABIs, so a 32-bit phone refuses the APK instead of crashing.
#
# Signed with the upload key only when app/android/key.properties exists;
# otherwise with the debug key, and Android will not install it over a
# release from GitHub (or the other way round) without an uninstall. Its
# versionCode is pubspec's +N, below every CI build (100 and up), so it also
# cannot replace a GitHub release APK in place.
#
# The app declares android:hasFragileUserData, so Android 10+ offers "Keep
# app data" when it is uninstalled, unticked. Kept data keeps the old
# signature with it, and a build with another signature then fails to
# install ("App not installed as package conflicts with an existing
# package"): whoever switches must leave that box unticked. The note below
# says so; the GitHub release notes (release.yml) do too.
set -euo pipefail
cd "$(dirname "$0")/.."/app
export JAVA_HOME="${JAVA_HOME:-/opt/homebrew/opt/openjdk@17}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

# An Android app built with a Flutter below 3.47.8 accepts https certificates
# forged with leaked keys (GHSA-frr6-h895-5pxp): no such APK leaves here.
# FLUTTER=/path/to/bin/flutter picks another copy than the one on the PATH.
FLUTTER="${FLUTTER:-flutter}"
OLDEST=3.47.8
HAVE="$("$FLUTTER" --version --machine | sed -n 's/.*"frameworkVersion": *"\([0-9.]*\).*/\1/p')"
if [ "$(printf '%s\n' "$OLDEST" "${HAVE:-0}" | sort -V | head -n 1)" != "$OLDEST" ]; then
  echo "This Flutter (${HAVE:-unknown version}) is too old: an Android app built with it accepts" >&2
  echo "some forged https certificates. Use $OLDEST or later: flutter upgrade, or" >&2
  echo "  FLUTTER=/path/to/bin/flutter bash scripts/build_share_apk.sh" >&2
  exit 1
fi

"$FLUTTER" build apk --release --target-platform android-arm64
OUT="build/app/outputs/flutter-apk/app-release.apk"
VERSION="$(grep '^version:' pubspec.yaml | awk '{print $2}' | cut -d+ -f1)"
DEST="$HOME/Desktop/Chopstats-share/Chopstats-$VERSION.apk"
mkdir -p "$(dirname "$DEST")"
cp "$OUT" "$DEST"
ls -lh "$DEST"
echo "arm64 build ready: $DEST"
echo "NOTE: arm64 only — correct for every phone since ~2017. Emulators"
echo "and ancient 32-bit devices need: flutter build apk --release --split-per-abi"
echo "(app-armeabi-v7a-release.apk; it cannot upgrade in place from this one)."
if [ ! -f android/key.properties ]; then
  echo
  echo "Signed with the DEBUG key (no android/key.properties). Tell whoever gets it:"
  echo "  Android will not install this APK over a GitHub or Google Play build of"
  echo "  Chopstats, or those over it. To switch: export your log (Settings › Export"
  echo "  Data), uninstall the app (if Android offers \"Keep app data\", leave it"
  echo "  unticked), install the other APK, then import the file."
fi
