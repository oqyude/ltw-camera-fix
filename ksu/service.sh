#!/system/bin/sh
# Late-start: make sure the Xposed module APK is installed and enabled in Vector.
MODDIR=${0%/*}
APK="$MODDIR/ltwcamfix.apk"
PKG=ru.oqyude.ltwcamerafix
TARGET=com.microsoft.appmanager
CLI=/data/adb/lspd/cli

until [ "$(getprop sys.boot_completed)" = "1" ]; do sleep 2; done
sleep 10

if ! pm path "$PKG" >/dev/null 2>&1; then
    pm install -r "$APK" >/dev/null 2>&1 || pm install -r "$APK"
fi

if [ -x "$CLI" ]; then
    "$CLI" modules enable "$PKG" >/dev/null 2>&1
    "$CLI" scope set "$PKG" "$TARGET" >/dev/null 2>&1
    "$CLI" scope add "$PKG" "$TARGET/0" >/dev/null 2>&1
fi
