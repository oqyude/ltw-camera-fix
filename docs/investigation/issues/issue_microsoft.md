# Draft report → Microsoft (Phone Link / Link to Windows)

**Title:** Link to Windows (`com.microsoft.appmanager`) crashes with `UnsupportedOperationException` when the phone exposes cameras with `LENS_FACING_EXTERNAL`

## Summary

The "phone as webcam" feature dies immediately on devices whose `CameraManager.getCameraIdList()`
contains a camera with `ANDROID_LENS_FACING = LENS_FACING_EXTERNAL (2)`.
The app maps only `FRONT(0)`/`BACK(1)` and throws an exception for anything else, uncaught, on the
main thread. The crash happens **before** any camera is opened, so the Windows side just stays in
"connecting", while the separate `connectedDevice` foreground service keeps the link alive — which
looks like "the service works but the camera doesn't".

## Environment

| | |
|---|---|
| Phone | Xiaomi POCO F6 (`peridot`), Android 17 (SDK 37), custom ROM crDroid `v13.1-20261121` (also `v13.0-BETA-20261002`) |
| App | Link to Windows **1.26102.152.0** (also reproduced on **1.26101.106.0**) |
| PC | Windows 11, Phone Link with the camera feature |
| Phone camera config | 8 HAL cameras; ids 6 and 7 report `LENS_FACING = EXTERNAL` (vendor "virtual" cameras, resource cost 0) |

## Stack trace (logcat)

```
FATAL EXCEPTION: main
Process: com.microsoft.appmanager, PID: 6004
java.lang.UnsupportedOperationException
  at ge0.a(:3)
  at com.microsoft.mmx.agents.camera.CameraManagerWrapper.getCameraFace(:36)
  at com.microsoft.mmx.agents.camera.CameraManagerWrapper.getCameraIdsForCameraFace(:27)
  at com.microsoft.mmx.agents.camera.StreamSessionCameraService.getCameraThatSupportsMode(:3)
  at com.microsoft.mmx.agents.camera.StreamSessionCameraService.openInitialCamera(:13)
  at com.microsoft.mmx.agents.camera.StreamSessionCameraService.initializeCameraAsync(:6)
  at com.microsoft.mmx.agents.camera.CameraStreamService.initializeCameraAsync(:31)
  at com.microsoft.mmx.agents.camera.ui.viewmodels.StreamConnectingViewModel.setupStream(:6)
  at com.microsoft.mmx.agents.camera.ui.viewmodels.StreamConnectingViewModel.onStartView(:16)
  at com.microsoft.mmx.agents.camera.ui.views.CameraStreamContentKt$lambda$0$0$0(:4)
```

Timing: `CameraStreamActivity` created → **25 ms** → `CameraManagerGlobal: Connecting to camera
service` → **25 ms** → crash. No camera `CONNECT` is registered by the camera service at all.

## Where the code goes wrong (decompiled from the shipped APK)

`CameraManagerWrapper.getCameraFace(String)`:

```kotlin
val c = cameraManager.getCameraCharacteristics(cameraId)
when (c.get(CameraCharacteristics.LENS_FACING)!!.toInt()) {
    CameraCharacteristics.LENS_FACING_FRONT  -> CameraFace.FRONT   // 0
    CameraCharacteristics.LENS_FACING_BACK   -> CameraFace.BACK    // 1
    else -> throw UnsupportedOperationException()                  // <-- here
}
```

`CameraFace` enum contains only `FRONT` and `BACK`; `getCameraIdsForCameraFace()` iterates the
whole `cameraIdList` without filtering external cameras, and nothing in `setupStream`/`onStartView`
catches the exception, so the process dies.

## Suggested fix

- Treat unknown `LENS_FACING` values as "unsupported camera" and skip them (`mapNotNull`), instead of
  throwing. `LENS_FACING_EXTERNAL` is a legal platform value since Android 6 and is common on
  devices with USB / vendor virtual cameras.
- Optionally add `CameraFace.EXTERNAL` to the model, or filter `LENS_FACING_EXTERNAL` in the
  enumeration step.
- Wrap `setupStream()` so a camera-enumeration failure surfaces as a UI error, not a process crash.

## How to reproduce without this exact phone

Any Android device whose camera list contains an external camera (USB UVC webcam plugged in, or a
vendor build exposing virtual cameras with `LENS_FACING_EXTERNAL`) reproduces the crash, because the
exception is thrown during enumeration, before any hardware is used.

## Impact

On such devices the camera feature is unusable — every attempt kills the app process; the camera
foreground service dies with it and is restarted by the OS, which looks like a "reconnect loop".

Contact: oqyude. Can provide full logcat, `dumpsys media.camera`, `dumpsys package`, and the APK
decompilation excerpt on request.
