# Draft issue → crDroid / peridot maintainer

**Title:** `peridot (Android 17, crDroid 13.x): HAL cameras 6 and 7 are exposed to apps with LENS_FACING_EXTERNAL, which crashes third-party camera consumers`

## Device / build

| | |
|---|---|
| Device | Xiaomi POCO F6 (`24069PC21G`, `peridot`, SM8635 / `pineapple`) |
| ROM | crDroid `v13.1-20261121` (previously reproduced identically on `v13.0-BETA-20261002`) |
| Android | 17 / SDK 37, system build `CP2A.260605.016` |
| Vendor | unchanged HyperOS 16 blobs: `POCO/peridot_global/peridot:16/BP2A.250605.031.A3/OS3.0.6.0.WNPMIXM`, SPL 2026-02-01 |
| Kernel | 6.1.174 |
| Camera HAL | `/odm/bin/hw/vendor.qti.camera.provider-service_64`, `camera.xiaomi.so` (MIHAL) over `camx.device-impl.so` |
| Root | KernelSU (only used for `dumpsys`/tombstone collection; nothing was modified) |

## Problem

`CameraManager.getCameraIdList()` on this build includes two vendor cameras that report
`ANDROID_LENS_FACING = LENS_FACING_EXTERNAL (2)` and a `resource_cost` of 0. Any app that
assumes the classic two-value model (front/back) breaks. Concrete victim observed:
Microsoft Link to Windows (`com.microsoft.appmanager`) throws
`java.lang.UnsupportedOperationException` while enumerating cameras and the whole process dies
on every camera-open attempt.

## Evidence (`adb shell dumpsys media.camera`, read-only)

```
Number of camera devices: 8
Number of normal camera devices: 3
Number of public camera devices visible to API1: 3
    Device 0 maps to "0"
    Device 1 maps to "1"
    Device 2 maps to "5"
```

Per HAL device (`android.lens.facing`, from the static info section):

| HAL id | facing | capabilities | logical type | physicalIds | resource cost |
|---|---|---|---|---|---|
| 0 | BACK | 13 (BACKWARD_COMPATIBLE, RAW, …) | 0 | — | 98 |
| 1 | FRONT | 13 | 0 | — | 98 |
| 2 | BACK | 12 | 0 | — | 98 |
| 3 | BACK | 14 (+LOGICAL_MULTI_CAMERA) | 0 | `[2 0]` | 98 |
| 4 | BACK | 14 (+LOGICAL_MULTI_CAMERA) | 7 | `[2 0]` | 0 |
| 5 | FRONT | 13 | 7 | — | 0 |
| **6** | **EXTERNAL** | 3 (`PRIVATE_REPROCESSING BURST_CAPTURE YUV_REPROCESSING`) | — | — | 0 |
| **7** | **EXTERNAL** | 3 | — | — | 0 |

Devices 6/7 have a 12000×9000 pixel array and the vendor key
`com.xiaomi.sessionparams.clientName` — i.e. Xiaomi's service/virtual cameras, not user-facing
lenses. Each has a fixed lens (no rotation), so `EXTERNAL` looks like a metadata workaround.

All of them are returned by `getCameraIdList()` to third-party apps (nothing marks them
hidden / physical-child), which is where the crash comes from.

## Reproducer (any app)

1. Open Microsoft Link to Windows → "Camera" from a paired Windows 11 PC (or any Camera2 app that maps
   `LENS_FACING` to an enum with FRONT/BACK only).
2. The app dies immediately:
```
java.lang.UnsupportedOperationException
  at com.microsoft.mmx.agents.camera.CameraManagerWrapper.getCameraFace(:36)
  at com.microsoft.mmx.agents.camera.CameraManagerWrapper.getCameraIdsForCameraFace(:27)
  at com.microsoft.mmx.agents.camera.StreamSessionCameraService.getCameraThatSupportsMode(:3)
  ...
```
3. No `CONNECT` for that package appears in the camera service event log — the crash happens
   during enumeration, before `openCamera()`.

## What I'd ask

1. Hide devices 6 and 7 from applications the way HyperOS/MIUI does (either `isHidden` /
   `ANDROID_REQUEST_AVAILABLE_CAPABILITIES` handling in the device tree, or whatever
   mechanism this camera config supports), **or** correct their `LENS_FACING` metadata if the
   vendor blob allows it via `camxoverridesettings.txt` / MIHAL config.
2. If you know they are intentionally exposed (e.g. for a specific feature), a pointer to the
   config that controls it would be enough — I can then decide whether my usage is wrong.
3. Confirm whether the same cameras were visible on your Android 16 builds. On this device the
   camera feature worked before the Android 17 move, and the vendor partition (hence the HAL
   metadata) did not change — so I suspect AOSP's `CameraService` exposes what MIUI's framework
   used to filter out.

## Secondary, separate defect (native)

`/data/tombstones/tombstone_02` (2026-12-01 17:33:08): `SIGABRT` in
`mihal::VirtualSession::processRequest` ← `mihal::VirtualCamera::processCaptureRequest` ←
`camx.device-impl.so::CameraDeviceSession::processOneCaptureRequest`, triggered by a third-party
browser opening camera **4** with a 640×480 YUV stream (`ImageReader-640x480f23m2`).
`camxoverridesettings.txt` has `raiserecoverysigabrt=TRUE`, so an internal check aborts the whole
provider; the provider restarts and re-adds devices ~3 s later. Full tombstone available on request.

Contact: oqyude (GitHub/Telegram as you prefer). Happy to run any read-only diagnostic you need.
