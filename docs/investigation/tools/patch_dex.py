"""Patch CameraManagerWrapper.getCameraFace in classes3.dex.

Before:  invoke-static {}, Lge0;->a()V   -> throws UnsupportedOperationException
After:   3x nop                          -> falls through to `const/4 v0,0; return-object v0`
                                           i.e. camera with unknown LENS_FACING returns null
                                           and is skipped by the enumeration loop.

Works on the APK pulled to the PC; the device is not touched by this script.
"""
import hashlib, struct, zipfile, zlib, sys, os
from loguru import logger
logger.remove()
from androguard.core.dex import DEX

SRC_APK = "inventory/apk/base.apk"
OUT_APK = "patch/base_patched_unsigned.apk"
DEX_NAME = "classes3.dex"
CLS = "Lcom/microsoft/mmx/agents/camera/CameraManagerWrapper;"
METHOD = "getCameraFace"

z = zipfile.ZipFile(SRC_APK)
blob = bytearray(z.read(DEX_NAME))
d = DEX(bytes(blob))

cls = [c for c in d.get_classes() if c.get_name() == CLS][0]
meth = [m for m in cls.get_methods() if m.get_name() == METHOD][0]
code = meth.get_code()

pos = code.offset + 16
call_off = None
for ins in code.get_bc().get_instructions():
    out = ins.get_output() or ""
    if ins.get_name() == "invoke-static" and out.endswith("->a()V"):
        call_off = (pos, ins.get_length(), out)
    pos += ins.get_length()
if call_off is None:
    sys.exit("call site not found")
off, ln, out = call_off
if ln != 6:
    sys.exit("unexpected instruction length %d" % ln)
print("patching %s at byte %d" % (out, off))

blob[off:off + 6] = b"\x00" * 6

# DEX header: signature = SHA-1(bytes[32:]) at 12..32, checksum = Adler-32(bytes[12:]) at 8..12
blob[12:32] = hashlib.sha1(bytes(blob[32:])).digest()
blob[8:12] = struct.pack("<I", zlib.adler32(bytes(blob[12:])) & 0xFFFFFFFF)

d2 = DEX(bytes(blob))
cls2 = [c for c in d2.get_classes() if c.get_name() == CLS][0]
m2 = [m for m in cls2.get_methods() if m.get_name() == METHOD][0]
print("--- patched %s ---" % METHOD)
for ins in m2.get_code().get_bc().get_instructions():
    print("   %-26s %s" % (ins.get_name(), ins.get_output() or ""))

os.makedirs("patch", exist_ok=True)
SKIP = ("META-INF/MANIFEST.MF", "META-INF/MSFTSIG.SF", "META-INF/MSFTSIG.RSA")
with zipfile.ZipFile(SRC_APK) as zin, zipfile.ZipFile(OUT_APK, "w") as zout:
    for item in zin.infolist():
        if item.filename in SKIP or (item.filename.startswith("META-INF/")
                                     and item.filename.endswith((".SF", ".RSA", ".DSA"))):
            continue
        data = zin.read(item.filename)
        if item.filename == DEX_NAME:
            data = bytes(blob)
        zout.writestr(item, data, compress_type=item.compress_type)
print("wrote", OUT_APK, os.path.getsize(OUT_APK), "bytes")
