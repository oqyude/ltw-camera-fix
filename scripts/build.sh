#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

VERSION="${VERSION:-$(date +%Y.%m.%d)}"
MODULE_ID="ltw_camera_fix"
APK_PKG="ru.oqyude.ltwcamerafix"
OUT="$ROOT/dist"
BUILD="$ROOT/build"

# --- toolchain ---------------------------------------------------------------
SDK="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-$HOME/scoop/apps/android-clt/current}}"
[ -d "$SDK" ] || { echo "Android SDK not found (set ANDROID_SDK_ROOT)"; exit 1; }
BT="$(ls -d "$SDK"/build-tools/*/ 2>/dev/null | sort -V | tail -1)"; BT="${BT%/}"
AJAR="$(ls -d "$SDK"/platforms/android-*/android.jar 2>/dev/null | sort -V | tail -1)"
[ -n "$BT" ] && [ -n "$AJAR" ] || { echo "build-tools or platform missing in $SDK"; exit 1; }

tool() { # first existing file among foo, foo.bat, foo.exe in build-tools, else PATH
  for c in "$BT/$1" "$BT/$1.bat" "$BT/$1.exe"; do
    [ -f "$c" ] && { printf '%s\n' "$c"; return 0; }
  done
  command -v "$1" 2>/dev/null || { echo "tool $1 not found" >&2; return 1; }
}

run_tool() { # run a (possibly Windows .bat) tool with arguments
  local t="$1"; shift
  case "$t" in
    *.bat) cmd //c "$(cygpath -w "$t")" "$@" ;;
    *)     "$t" "$@" ;;
  esac
}

JAVAC="$(command -v javac || echo "${JAVA_HOME:-}/bin/javac")"
JAR="$(command -v jar || echo "${JAVA_HOME:-}/bin/jar")"
[ -x "$JAVAC" ] || { echo "javac not found (set JAVA_HOME)"; exit 1; }
D8="$(tool d8)"; AAPT2="$(tool aapt2)"; ZIPALIGN="$(tool zipalign)"; APKSIGNER="$(tool apksigner)"

KS="$ROOT/keystore/dev.jks"
KS_PASS="ltwpatch"; KS_ALIAS="ltw"

echo "== clean"
rm -rf "$BUILD" "$OUT"
mkdir -p "$BUILD/classes" "$BUILD/dex" "$OUT"

echo "== javac"
"$JAVAC" --release 11 -classpath "$AJAR" -d "$BUILD/classes" \
  $(find module/src module/stubs -name '*.java')

echo "== jar (module classes / api stubs)"
"$JAR" cf "$BUILD/module.jar" -C "$BUILD/classes" ru
"$JAR" cf "$BUILD/stubs.jar" -C "$BUILD/classes" de

echo "== d8"
run_tool "$D8" --release --min-api 29 --lib "$AJAR" --lib "$BUILD/stubs.jar" \
  --output "$BUILD/dex" "$BUILD/module.jar"

echo "== aapt2 link"
run_tool "$AAPT2" link -o "$BUILD/base.apk" --manifest module/AndroidManifest.xml \
  -I "$AJAR" --min-sdk-version 29 --target-sdk-version 36 \
  --version-code "${VERSION_CODE:-1}" --version-name "$VERSION"

echo "== pack apk"
python3 scripts/pack.py "$BUILD/base.apk" "$BUILD/ltwcamfix-unsigned.apk" \
  "$BUILD/dex/classes.dex" module/assets/xposed_init

echo "== zipalign + sign"
run_tool "$ZIPALIGN" -f 4 "$BUILD/ltwcamfix-unsigned.apk" "$BUILD/ltwcamfix-aligned.apk"
run_tool "$APKSIGNER" sign --ks "$KS" --ks-key-alias "$KS_ALIAS" \
  --ks-pass "pass:$KS_PASS" --key-pass "pass:$KS_PASS" \
  --out "$OUT/$APK_PKG-$VERSION.apk" "$BUILD/ltwcamfix-aligned.apk"
run_tool "$APKSIGNER" verify --print-certs "$OUT/$APK_PKG-$VERSION.apk" | head -3

echo "== ksu module zip"
cp -r ksu "$BUILD/ksu"
cp "$OUT/$APK_PKG-$VERSION.apk" "$BUILD/ksu/ltwcamfix.apk"
sed -e "s/^version=.*/version=$VERSION/" \
    -e "s/^versionCode=.*/versionCode=$(date +%y%m%d)/" \
    "$BUILD/ksu/module.prop" > "$BUILD/ksu/module.prop.tmp"
mv "$BUILD/ksu/module.prop.tmp" "$BUILD/ksu/module.prop"
( cd "$BUILD/ksu" && python3 -m zipfile -c "$OUT/$MODULE_ID-$VERSION.zip" \
    module.prop customize.sh service.sh ltwcamfix.apk )
ls -lh "$OUT"
