#!/usr/bin/env python3
"""Copy classes.dex and asset files into the APK produced by aapt2.

Asset paths are stored relative to the module root: <module>/assets/x -> assets/x
"""
import os
import sys
import zipfile

src, out, dex, *assets = sys.argv[1:]
with zipfile.ZipFile(src) as zin, zipfile.ZipFile(out, "w") as zout:
    for item in zin.infolist():
        zout.writestr(item, zin.read(item.filename), compress_type=item.compress_type)
    zout.write(dex, "classes.dex")
    for a in assets:
        arc = a[a.index("assets/"):] if "assets/" in a else os.path.basename(a)
        zout.write(a, arc)
        print("added", arc)
print("packed", out)
