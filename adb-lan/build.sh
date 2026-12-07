#!/usr/bin/env bash
# Build the installable KernelSU/Magisk zip for the adb-lan module.
# Usage: ./build.sh [output-dir]        (default: ../dist)
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${1:-$HERE/../dist}"
mkdir -p "$OUT"

VERSION="$(sed -n 's/^version=//p' "$HERE/module.prop" | tr -d '\r')"
ZIP="$OUT/adb-lan-toggle-$VERSION.zip"

python3 - "$HERE" "$ZIP" <<'PY'
import pathlib, sys, zipfile

root, out = pathlib.Path(sys.argv[1]), sys.argv[2]
files = ["module.prop", "action.sh", "uninstall.sh", "customize.sh"]

with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    for name in files:
        data = (root / name).read_bytes()
        # a CRLF here means the shell script will fail on the device ("unmatched if")
        if b"\r" in data:
            sys.exit("refusing to pack %s: CRLF line endings" % name)
        info = zipfile.ZipInfo(name)
        info.external_attr = (0o100000 | (0o755 if name.endswith(".sh") else 0o644)) << 16
        info.compress_type = zipfile.ZIP_DEFLATED
        z.writestr(info, data)
print("built", out)
PY

echo "zip: $ZIP"
