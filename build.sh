#!/usr/bin/env bash
# Build the LTW Camera Fix Xposed APK and package it as a KernelSU/Magisk module zip.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

VERSION="${VERSION:-$(date +%Y.%m.%d)}"
VERSION_CODE="${VERSION_CODE:-$(date +%y%m%d)}"
MODULE_ID="ltw_camera_fix"
APK_PKG="ru.oqyude.ltwcamerafix"
OUT="$ROOT/dist"
BUILD="$ROOT/build"

die() { echo "error: $*" >&2; exit 1; }

# --- toolchain ---------------------------------------------------------------
# The SDK is never hardcoded: point ANDROID_SDK_ROOT (or ANDROID_HOME) at it.
SDK="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
[ -n "$SDK" ] || die "Android SDK not found: set ANDROID_SDK_ROOT (or ANDROID_HOME) to the SDK root"
[ -d "$SDK" ] || die "Android SDK directory does not exist: $SDK"

BT="$(ls -d "$SDK"/build-tools/*/ 2>/dev/null | sort -V | tail -1 || true)"; BT="${BT%/}"
AJAR="$(ls -d "$SDK"/platforms/android-*/android.jar 2>/dev/null | sort -V | tail -1 || true)"
[ -n "$BT" ] || die "no build-tools in $SDK (install e.g. 'build-tools;37.0.0')"
[ -n "$AJAR" ] || die "no platform in $SDK (install e.g. 'platforms;android-37.0')"

tool() { # prefer the newest build-tools copy, fall back to PATH
  if [ -x "$BT/$1" ]; then printf '%s\n' "$BT/$1"; return 0; fi
  command -v "$1" 2>/dev/null && return 0
  die "required tool '$1' not found in $BT or PATH"
}

run_tool() { # run a toolchain binary: run_tool <tool> [args...]
  local t="$1"; shift
  case "$t" in
    *.bat|*.exe|*.cmd) "$t" "$@" ; return $? ;;  # Windows launcher: unchanged route
  esac
  # NixOS has no /bin/bash, so SDK wrapper scripts (d8, apksigner) that start
  # with '#!/bin/bash' fail with exit 126 "bad interpreter: No such file or
  # directory" when executed directly. Re-exec such scripts through the bash
  # from PATH (the wrapper only needs *a* bash); real ELF binaries run as-is.
  if [ -f "$t" ] && [ "$(head -c 2 -- "$t" 2>/dev/null)" = '#!' ]; then
    bash "$t" "$@"
  else
    "$t" "$@"
  fi
}

JAVAC="${JAVA_HOME:+$JAVA_HOME/bin/javac}"
JAVAC="${JAVAC:-$(command -v javac || true)}"
[ -x "$JAVAC" ] || die "javac not found: install a JDK 17+ or set JAVA_HOME"
JAR="$(dirname "$JAVAC")/jar"
[ -x "$JAR" ] || die "jar not found next to javac ($JAVAC)"
KEYTOOL="$(dirname "$JAVAC")/keytool"
[ -x "$KEYTOOL" ] || KEYTOOL="$(command -v keytool || true)"
[ -x "$KEYTOOL" ] || die "keytool not found: install a full JDK"

export PATH="$(dirname "$JAVAC"):$PATH"
D8="$(tool d8)"
AAPT2="$(tool aapt2)"
ZIPALIGN="$(tool zipalign)"
APKSIGNER="$(tool apksigner)"
command -v python3 >/dev/null 2>&1 || die "python3 not found (needed to pack the APK)"

# --- signing -----------------------------------------------------------------
# Release builds: ANDROID_KEYSTORE + ANDROID_KEYSTORE_PASS (alias via
# ANDROID_KEYSTORE_ALIAS, default "ltw"). Without them a throwaway debug key is
# generated per build, so the APK cannot be updated in place over a release install.
if [ -n "${ANDROID_KEYSTORE:-}" ]; then
  KS="$ANDROID_KEYSTORE"
  [ -f "$KS" ] || die "ANDROID_KEYSTORE is set but the file does not exist: $KS"
  KS_PASS="${ANDROID_KEYSTORE_PASS:-}"
  [ -n "$KS_PASS" ] || die "ANDROID_KEYSTORE is set but ANDROID_KEYSTORE_PASS is empty"
  KS_ALIAS="${ANDROID_KEYSTORE_ALIAS:-ltw}"
  KEY_PASS="${ANDROID_KEYSTORE_KEY_PASS:-$KS_PASS}"
  SIGN_NOTE="release keystore $KS (alias $KS_ALIAS)"
else
  KS="$BUILD/debug.keystore"
  KS_PASS="android"
  KS_ALIAS="androiddebugkey"
  KEY_PASS="android"
  SIGN_NOTE="debug key generated in $KS"
  echo "warning: ANDROID_KEYSTORE is not set — signing with a throwaway debug key." >&2
  echo "warning: install it on top of a release-signed build only after uninstalling that one." >&2
fi

echo "== clean"
rm -rf "$BUILD" "$OUT"
mkdir -p "$BUILD/classes" "$BUILD/dex" "$OUT"

if [ ! -f "$KS" ]; then
  echo "== debug keystore"
  run_tool "$KEYTOOL" -genkeypair -keystore "$KS" -storetype PKCS12 -alias "$KS_ALIAS" \
    -storepass "$KS_PASS" -keypass "$KEY_PASS" -keyalg RSA -keysize 2048 -validity 10000 \
    -dname "CN=Android Debug,O=Android,C=US" >/dev/null
fi

echo "== javac"
mapfile -t SOURCES < <(find module/src module/stubs -name '*.java')
run_tool "$JAVAC" --release 11 -classpath "$AJAR" -d "$BUILD/classes" "${SOURCES[@]}"

echo "== jar (module classes / api stubs)"
run_tool "$JAR" cf "$BUILD/module.jar" -C "$BUILD/classes" ru
run_tool "$JAR" cf "$BUILD/stubs.jar" -C "$BUILD/classes" de

echo "== d8"
run_tool "$D8" --release --min-api 29 --lib "$AJAR" --lib "$BUILD/stubs.jar" \
  --output "$BUILD/dex" "$BUILD/module.jar"

echo "== aapt2 link"
run_tool "$AAPT2" link -o "$BUILD/base.apk" --manifest module/AndroidManifest.xml \
  -I "$AJAR" --min-sdk-version 29 --target-sdk-version 36 \
  --version-code "$VERSION_CODE" --version-name "$VERSION"

echo "== pack apk"
python3 pack.py "$BUILD/base.apk" "$BUILD/ltwcamfix-unsigned.apk" \
  "$BUILD/dex/classes.dex" module/assets/xposed_init

echo "== zipalign + sign ($SIGN_NOTE)"
run_tool "$ZIPALIGN" -f 4 "$BUILD/ltwcamfix-unsigned.apk" "$BUILD/ltwcamfix-aligned.apk"
run_tool "$APKSIGNER" sign --ks "$KS" --ks-key-alias "$KS_ALIAS" \
  --ks-pass "pass:$KS_PASS" --key-pass "pass:$KEY_PASS" \
  --out "$OUT/$APK_PKG-$VERSION.apk" "$BUILD/ltwcamfix-aligned.apk"
run_tool "$APKSIGNER" verify --print-certs "$OUT/$APK_PKG-$VERSION.apk" > "$BUILD/certs.txt"
head -3 "$BUILD/certs.txt"

echo "== KSU module zip"
STAGE="$BUILD/ksu"
mkdir -p "$STAGE"
cp module.prop customize.sh service.sh "$STAGE/"
cp "$OUT/$APK_PKG-$VERSION.apk" "$STAGE/ltwcamfix.apk"
sed -e "s/^version=.*/version=$VERSION/" \
    -e "s/^versionCode=.*/versionCode=$VERSION_CODE/" \
    "$STAGE/module.prop" > "$STAGE/module.prop.tmp"
mv "$STAGE/module.prop.tmp" "$STAGE/module.prop"
# The zip must carry the executable bit; a Windows checkout in CI would not.
chmod 0755 "$STAGE/customize.sh" "$STAGE/service.sh"
( cd "$STAGE" && python3 -m zipfile -c "$OUT/$MODULE_ID-$VERSION.zip" \
    module.prop customize.sh service.sh ltwcamfix.apk )
ls -lh "$OUT"
