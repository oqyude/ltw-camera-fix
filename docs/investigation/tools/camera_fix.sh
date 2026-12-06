#!/usr/bin/env bash
# Start Link to Windows with the camera-enumeration filter (Frida).
#
# What it does:
#   1. checks the device is attached,
#   2. starts /data/local/tmp/frida-server if it is not running,
#   3. spawns com.microsoft.appmanager under tools/hook3.js.
#
# The fix lives only while this session runs: close it (Ctrl-C) or reboot the phone
# and the app is back to crashing on the external cameras.
#
# Requires on the PC: python frida-tools (`pip install frida-tools`),
# frida-server on the device in /data/local/tmp (pushed once, root).
set -u
cd "$(dirname "$0")"
export MSYS_NO_PATHCONV=1

adb get-state >/dev/null 2>&1 || { echo "нет устройства (adb get-state failed)"; exit 1; }

if [ -z "$(adb shell 'pidof frida-server' 2>/dev/null | tr -d '\r')" ]; then
  echo "starting frida-server..."
  adb shell 'ls -l /data/local/tmp/frida-server >/dev/null 2>&1 || echo "NO_SERVER"'
  if adb shell 'ls /data/local/tmp/frida-server' >/dev/null 2>&1; then
    adb shell 'nohup /data/local/tmp/frida-server >/data/local/tmp/frida.log 2>&1 &'
    sleep 2
  else
    echo "frida-server отсутствует в /data/local/tmp — см. tools/frida-server (adb push)"
    exit 1
  fi
fi

echo "attaching to com.microsoft.appmanager (Ctrl-C to detach)..."
exec frida -U -f com.microsoft.appmanager -l hook3.js
