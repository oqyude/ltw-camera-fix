# Android 16 (API 36) → Android 17 (API 37): camera delta that can break a vendor-built HAL

**Scope.** Desk research only. Target device: crDroid 13.0-BETA, Android 17 / SDK 37 system on
`peridot` (POCO F6, SM8635/pineapple), **vendor partition still Android 16 HyperOS**
(`...:16/BP2A.250605.031.A3/OS3.0.6.0.WNPMIXM`, vendor SPL 2026-02-01), camera HAL
`camera.xiaomi.so` (MIHAL over Qualcomm CAMX). Observed failure: native `abort()` inside
`mihal::VirtualSession::processRequest`, reached from
`CameraDeviceSession::processOneCaptureRequest`, i.e. the HAL accepted the session
configuration and then died while **processing a capture request**.

**Method.** I diffed real AOSP trees at `refs/heads/android16-release` vs
`refs/heads/android17-release` for:

| Repo / path | What it gives |
|---|---|
| `frameworks/av/services/camera/libcameraservice` (full archive diff, 114 files changed) | CameraService + Camera3Device + AIDL glue |
| `frameworks/av/camera/aidl` | app↔cameraserver AIDL (`ICameraService`, `ICameraDeviceUser`) |
| `hardware/interfaces/camera` | the **HAL** AIDL (device v1..v4, metadata, provider) |
| `system/media/camera/docs/metadata_definitions.xml` | every metadata tag + `hal_version` + `aconfig_flag` |
| `build/release/aconfig/cp2a/com.android.internal.camera.flags` | **released** flag values (`cp2a` = `aosp_current` for android17-release) |
| `frameworks/base .../camera2/params/OutputConfiguration.java`, `.../content/res/CameraCompatibilityInfo.java` | app-visible config object |
| developer.android.com API-37 release notes; androidx CameraX release notes | official statements |

Confidence labels used below: **Confirmed** (read directly in source/docs),
**Strong** (source + clear causal chain), **Plausible** (consistent with source but the
HAL-side behaviour is inferred), **Unverified** (no primary source; hypothesis only).

---

## 0. The single most important negative result

**There is no camera-specific "behavior change" in the Android 17 developer documentation.**
I fetched and read all three pages on 2026-12-05:

- `https://developer.android.com/about/versions/17/behavior-changes-all` — the only camera
  mention is **"Restrict implicit URI grants"** for `ACTION_IMAGE_CAPTURE`, and it is
  **deferred to Android 18** (`FLAG_GRANT_READ_URI_PERMISSION` will have to be explicit).
  No permission, FGS or stream-config change for camera.
- `https://developer.android.com/about/versions/17/behavior-changes-17` (targeting API 37) —
  camera section: none. FGS/audio hardening, `ACCESS_LOCAL_NETWORK`, static-final/JNI
  hardening, native DCL — nothing camera.
- `https://developer.android.com/about/versions/17/features` — no camera feature listed.

**Implication:** whatever breaks this device is *not* a documented app-facing policy change.
It is framework-internal (cameraserver ↔ HAL contract) or vendor-side. Everything below is
from source, not from the docs. Confidence: **Confirmed** (docs read).

---

## 1. CameraService / CameraProvider (AIDL) deltas

### 1.1 Four campaign flags are *on and read-only* in the shipped release

`build/release/aconfig/cp2a/com.android.internal.camera.flags/*_flag_values.textproto` — all
of the following are literally `state: ENABLED`, `permission: READ_ONLY` in `cp2a`
(`aosp_current` for `android17-release`):

`new_dynamic_range_profiles`, `multi_resolution_concurrent_readers`, `seamless_transitions`,
`camera_device_type_api`, `logical_multi_camera_additional_results`,
`vendor_defined_camera_extensions`, `device_removed_callback`, `camera_raw14_format`.

Why it matters: in Android 16 these paths were opt-in/trunk-staging. In 17 they are the
*only* path. A HAL validated against Android 16 sees code it has never seen. Confidence:
**Confirmed** (aconfig textprotos, `platform/build/release`, `android17-release`).

On-device check (read-only): `getprop | grep -i aconfig` is useless for read-only flags;
instead confirm the *effect* (see §1.4/§4), e.g. `dumpsys media.camera` and
`adb shell cmd device_config list` (camera flags are not in DeviceConfig — they are build-time).

### 1.2 New metadata tags for API 37 are *filtered* for an API-36 vendor — **unless the
vendor API level is missing**

`frameworks/av/services/camera/libcameraservice/aidl/VndkVersionMetadataTags.h` gains two
API-37 blocks (lines ~106–115 and ~149–158):

```
{37, { ANDROID_INFO_DEVICE_TYPE, ANDROID_SCALER_CONCURRENT_MULTI_RESOLUTION_FORMATS }},   // static
{37, { ANDROID_INFO_DEVICE_TYPE, ANDROID_LOGICAL_MULTI_CAMERA_ADDITIONAL_RESULTS }},      // dynamic
```

These are stripped from metadata crossing the HAL boundary by
`filterVndkKeys()` (`aidl/AidlUtils.cpp:369-401`), applied at
`device3/Camera3Device.cpp:4238` (every capture request), `aidl/AidlCameraDeviceUser.cpp:180`
(default request), `aidl/AidlCameraDeviceCallbacks.cpp:155` (results),
`aidl/AidlCameraService.cpp:124` (characteristics).

The gate is `getVNDKVersion()` (`utils/Utils.cpp:33-47`) →
`AVendorSupport_getVendorApiLevel()`, default **`__ANDROID_API_FUTURE__` = filter nothing**.
So if `ro.board.api_level` is absent/`0` on this vendor image, the new 37 tags are **not**
filtered and reach CAMX/MIHAL.

Why it matters: this is the one mechanism where an Android-17 framework can hand an
Android-16 HAL a tag from a newer metadata set — exactly "a request that carries an
unexpected configuration". Confidence: **Strong** (mechanism confirmed; whether the property
is present on peridot is unknown).

On-device check: `getprop ro.board.api_level` (expect `202504`-style vendor level, i.e. 36;
`getprop ro.vendor.api_level` too). If empty → mechanism armed.
Also `dumpsys media.camera` + `logcat -b all -s CameraService` on a failing open for
"Metadata key being filtered" (ALOGV, needs verbose).

### 1.3 HAL AIDL went to **v4** — new fields on structs that are already in use

`hardware/interfaces/camera/device/aidl/Android.bp` now freezes versions 1..4 (`4` dir is
new in 17). New in v4 (`device/aidl/android/hardware/camera/device/`):

| Struct / method | Addition | Risk to an old HAL |
|---|---|---|
| `Stream` | `boolean concurrentGroup` (multi-res concurrent outputs) | written by a v4 client into a v2/v3 HAL's `Stream[]`; AIDL must downgrade — *if* a path forgets, the HAL parses garbage stream fields |
| `HalStream` | `@nullable ExtendableType[] additionalOptions` (gralloc) | new buffer-allocation options |
| `ShutterMsg` | `StreamGroupState[] streamGroupState = {}` | HAL→framework only; empty for old HAL |
| `ICameraDevice` | `oneway void warmUp()` | called only for v4 HALs (`common/aidl/AidlProviderInfo.cpp:856-875`) |
| `ICameraDeviceUser.configureStreams(SessionConfigurationAndStreamIds)` / `updateOutputConfigurations()` | session-delta + surface replacement | client→service only; the service translates to per-stream `createStream` for old HALs |

Why it matters: `Stream` is the struct that defines the session. A single mis-marshalled
field does not fail at `configureStreams` (the HAL often just stores it) — it fails later,
in the first `processCaptureRequest`, which is precisely the observed stack.
Confidence: **Plausible** (an AIDL downgrade bug would break *all* old vendors, so AOSP
probably handles it; but this is the class of bug that produces exactly this symptom).

On-device check: `dumpsys media.camera | grep -A3 "Device.*version"` /
`logcat -b all | grep -i "getInterfaceVersion\|AIDL.*version"`; and
`service list | grep camera.provider` to see the provider instance version.

### 1.4 New mandatory tag: `ANDROID_INFO_DEVICE_TYPE` (incl. `VIRTUAL`)

`hardware/interfaces/camera/metadata/aidl/.../InfoDeviceType.aidl` (new in 17):
`BUILT_IN`, `EXTERNAL`, **`VIRTUAL`**, `UNKNOWN`.

`CameraProviderManager::ProviderInfo::DeviceInfo3::addDeviceTypeTag()`
(`common/CameraProviderManager.cpp:3141-3175`) *synthesises* the tag when the HAL does not
provide it (BUILT_IN, or EXTERNAL if hwlevel==EXTERNAL) and **adds it to
`ANDROID_REQUEST_AVAILABLE_CHARACTERISTICS_KEYS` and `..._RESULT_KEYS`**.
`device3/Camera3OutputUtils.cpp:191-207` injects it into every result if the HAL omits it.

Why it matters: it changes `CameraCharacteristics`/`CaptureResult` content that the *app*
sees, and it is on the API-37 VNDK filter list, so an API-36 HAL must never see it — a
double bookkeeping path (inject → filter) that is new code.
Confidence: **Confirmed** (source); impact on this crash: **low** — it is metadata
plumbing, not a request configuration.

On-device check: `adb shell dumpsys media.camera | grep -i deviceType`.

### 1.5 Error codes / session lifecycle

No new values in the HAL `ErrorCode.aidl`; the HAL AIDL diff for 16→17 is limited to the five
items in §1.3. `CameraService::ErrorCode` (service→app) also gained nothing camera-relevant in
this window. Session lifecycle changes are the *client-side*
`configureStreams`/`updateOutputConfigurations` delta API (§1.3) — invisible to a v2/v3 HAL.
Confidence: **Confirmed** (diff of `device/aidl/.../*.aidl`, 16 vs 17).

### 1.6 Rotation is no longer a static `int` — it is per-app `CameraCompatibilityInfo`

`frameworks/av/camera/aidl/android/hardware/ICameraService.aidl`: every
`getCameraInfo/openCameraDevice/...` signature replaces `int rotationOverride`
(`ROTATION_OVERRIDE_NONE/OVERRIDE_TO_PORTRAIT/ROTATION_ONLY`) with
`in CameraCompatibilityInfo compatInfo`. The class
(`frameworks/base/core/java/android/content/res/CameraCompatibilityInfo.java`) carries
`mRotateAndCropRotation`, `mShouldOverrideSensorOrientation`,
`mShouldLetterboxForCameraCompat`, `mDisplayRotationSandbox`,
`mShouldAllowTransformInverseDisplay`, and is computed **by WindowManager per app/activity**
("Camera Compatibility … for apps not adapted to large screens").

Why it matters: `CameraDeviceClient::createStreamLocked` passes
`static_cast<camera_stream_rotation_t>(outputConfiguration.getRotation())` into the HAL
`Stream.rotation`, and the sensor orientation shown to the app can now be overridden per app.
An app running in a foreground service (possibly letterboxed / PiP / multi-window) can get a
rotation/letterbox treatment it did not get on Android 16, and a HAL that maps rotation to a
CAMX `StreamConfig` may take a path it never validated.
Confidence: **Plausible** (mechanism confirmed; that this app triggers it is unverified).

On-device check: `dumpsys window | grep -i -A2 "camera compat"`,
`logcat -b all | grep -i "CameraCompatibility\|letterbox.*camera"`, and compare
`CameraCharacteristics.SENSOR_ORIENTATION` with the surface rotation requested.

---

## 2. Camera opening rules (permissions, app-ops, FGS)

### 2.1 App-op check became per-device and unconditional

Android 16 (`CameraService.cpp:4381-4397`): guarded by `flags::data_delivery_permission_checks()`,
`checkOp(OP_CAMERA, uid, package)` — the legacy global op.
Android 17 (`CameraService.cpp:4488-4500`): unconditional
`checkOperationForDevice(OP_CAMERA, uid, package, attributionTag, mClientAttribution.deviceId)`.

Why it matters: `deviceId` is an **AttributionSource** field. If the app is attributed to a
non-default device id (virtual device / companion device / cloned profile) the service now
resolves a device-scoped op; a device-scoped op with no explicit entry falls back to the
global one, but the *package + attributionTag* pair must also match. A denial here surfaces as
`ERROR_PERMISSION_DENIED` / open failure — **not** an abort.
Confidence: **Confirmed** (source); relevance to the abort: **low**.

On-device check: `adb shell cmd appops get com.microsoft.appmanager CAMERA`,
`adb shell dumpsys package com.microsoft.appmanager | grep -i "attribution\|deviceId"`.

### 2.2 Foreground watcher moved from *open* to *first frame*

16: `startWatchingMode(OP_CAMERA, package, WATCH_FOREGROUND_CHANGES)` at client creation.
17: `startCameraStreamingOps()` (`CameraService.cpp:4538-4564`) does
`checkPermissionsForCameraForStartDataDelivery()` + per-attribution
`startWatchingMode(...)`, and `finishCameraStreamingOps()` stops it.

Why it matters: the while-in-use/FGS gate is now enforced at **data delivery**, i.e. after the
session is configured and the first request is about to be submitted. An app that opens the
camera in the background and starts streaming later can pass `openCamera` and then be cut at
the first request — a *denial* path that did not exist in that exact place before. Still not an
abort, but it can explain "FGS keeps running, camera dies immediately at first frame".
Confidence: **Confirmed** (source); relevance: **medium as a symptom-shape match**.

On-device check: `logcat -b all | grep -E "Start camera streaming|Access for .* revoked|MODE_FOREGROUND"`,
`adb shell cmd appops get --uid com.microsoft.appmanager` after the failure.

### 2.3 FGS type requirements

No Android-17 change found: `FOREGROUND_SERVICE_CAMERA` + `android:foregroundServiceType="camera"`
is still the Android 11+ rule; the only 17 FGS change is **audio** hardening
(`behavior-changes-17`, "Background audio hardening"). Confidence: **Confirmed** (docs read);
i.e. do **not** expect the FGS rule itself to be the culprit.

---

## 3. Concurrent camera / multi-camera / multi-resolution

### 3.1 `camera_multi_client` (shared sessions) graduated — but needs a system file

All `flags::camera_multi_client()` guards are gone in 17 (`CameraDeviceClient.cpp`,
`CameraService.cpp`); shared mode is unconditional, and `getSharedStreamId()` became
`getSharedStreamIds()` with "reuse a streamId already owned by this client" logic
(`CameraDeviceClient.cpp:1313-1345`).

**But** shared mode is only offered for cameras listed in
`/system_ext/etc/shared_session_config.xml` (`config/SharedSessionConfigUtils.h:20-21`,
`CameraProviderManager.cpp:2106-2145`), a **system** (not vendor) file.
Confidence: **Confirmed**; on crDroid this file almost certainly does not exist → the shared
path is probably dead. Check: `ls -l /system_ext/etc/shared_session_config.xml`.

### 3.2 Multi-resolution got a *mode*, and a new rejection

`OutputConfiguration.java`: `mIsMultiResolution` → `mMultiResMode`
(`MULTI_RES_OFF=0`, `MULTI_RES_ON=1`, `MULTI_RES_ON_CONCURRENT=2`), and the public API changed
signature: `setMultiResolutionOutput()` → `setMultiResolutionOutput(MultiResolutionImageReader)`.
The service rejects `MULTI_RES_ON_CONCURRENT` unless the HAL advertises
`ANDROID_SCALER_CONCURRENT_MULTI_RESOLUTION_FORMATS`
(`utils/SessionConfigurationUtils.cpp:1022-1050`, `checkMultiResMode` →
`ERROR_ILLEGAL_ARGUMENT`).

Why it matters: an app compiled against the old API can still request a multi-resolution
output group; a group whose `concurrentGroup=true` reaches the HAL as a stream group it must
schedule concurrently (`Stream.concurrentGroup`, `ShutterMsg.streamGroupState`). Xiaomi's
`VirtualSession` is exactly the component that maps a logical group onto physical sessions —
an unschedulable group is a plausible `abort()` site.
Confidence: **Plausible** (source confirmed; HAL behaviour inferred).

On-device check: `logcat -b all | grep -E "multi-resolution|MultiRes|streamGroup"`,
`adb shell dumpsys media.camera | grep -i multi`.

### 3.3 "Virtual camera" is now a first-class device type

`ANDROID_INFO_DEVICE_TYPE_VIRTUAL` (§1.4). The virtual-device **id mapper** itself
(`utils/VirtualDeviceCameraIdMapper.*`, `companion.virtualdevice` cameras) is **not new** —
it exists identically in the 16 tree. So: reporting changed, remapping did not.
Confidence: **Confirmed** (files present in both trees).

---

## 4. Dynamic range / HDR / 10-bit

### 4.1 Twelve new DR profile bits, `hal_version="3.12"`, above `MAX`

`system/media/camera/docs/metadata_definitions.xml` (17 only) adds, with
`hal_version="3.12" aconfig_flag="new_dynamic_range_profiles"`:
`STANDARD_SMPTE_2094_50` (0x2000), `HLG10_SMPTE_2094_50` (0x4000),
`HDR10_SMPTE_2094_50` (0x8000), `HDR10_PLUS_SMPTE_2094_50`, and eight Dolby-Vision
`*_SMPTE_2094_50` variants. **`MAX` stays 0x1000** — the new bits live *above* the old
`MAX`, which is why the service now special-cases it:
`CameraDeviceClient.cpp:556-590` rejects any request whose OR'ed bitmap contains `MAX`
("unsupported PUBLIC_MAX dynamic range profile") and then iterates to
`ANDROID_REQUEST_AVAILABLE_DYNAMIC_RANGE_PROFILES_MAP_MAX_312`.

Why it matters: the enum space an app can read from
`DynamicRangeProfiles.getSupportedProfiles()` and write back into
`OutputConfiguration.setDynamicRangeProfile()` grew; the service's validation loop and the
"10-bit profile" classifier (`is10bitDynamicRangeProfile`, `SessionConfigurationUtils.cpp:333`)
both changed shape. A profile id the *HAL* does not know, arriving in
`ANDROID_CONTROL_DYNAMIC_RANGE_PROFILE` / `stream.dynamicRangeProfile`, is a classic
vendor-assert trigger.
Confidence: **Confirmed** (metadata XML + service code); HAL reaction: inferred.

### 4.2 This is not hypothetical — CameraX shipped a fix for exactly this on Android 17

Official `androidx.camera` 1.6.0 release note (2026-03-25):

> "Fixed a crash that occurs on certain **Android 17 (API 37)** devices or higher. When these
> devices expose new dynamic range profiles (e.g. `STANDARD_SMPTE_2094_50` (ID 8192)) that were
> unknown to CameraX 1.5.1 and earlier, the library … failed to handle these IDs appropriately,
> resulting in a `NullPointerException` or `IllegalArgumentException` during
> `ProcessCameraProvider.bindToLifecycle()`. … update to **1.5.2 / 1.6.0** … see issue
> 519796838."

Two readings, both useful:
1. It proves "Android 17 exposes DR profiles that old camera clients mishandle" is a *real,
   acknowledged* 16→17 break class.
2. It is a **Java** crash at bind time, not a HAL abort — so if the app on this device dies
   *inside the HAL*, its CameraX is probably ≥1.6 (or it uses Camera2 directly) and the DR
   problem, if any, is downstream (profile reaches the HAL).
Confidence: **Confirmed** (official release note). Relevance: **high as a class, medium as
the specific crash**.

### 4.3 Dataspace/size now come from `OutputConfiguration`, not from the ANativeWindow

`SessionConfigurationUtils.cpp:486-520` (17) replaced
`anw->query(NATIVE_WINDOW_WIDTH/HEIGHT/DEFAULT_DATASPACE)` with
`outputConfiguration.getWidth()/getHeight()/getDataspace()`; **only `format` is still
queried from the surface** (`NATIVE_WINDOW_FORMAT`). The TODO in-tree is literally
`b/417531963`.

Why it matters: for any stream whose `OutputConfiguration` was built **deferred** (surfaces
attached later, or replaced via the new `updateOutputConfigurations`), the dataspace the HAL
receives at `configureStreams` is now the *declared* one (possibly
`HAL_DATASPACE_UNKNOWN`/`imageFormatToDataspace(PRIVATE)`) rather than the consumer's real
10-bit dataspace. A 10-bit pixel format with an 8-bit/unknown dataspace is exactly the kind of
mismatch a vendor pipeline asserts on.
Confidence: **Strong** (code diff), HAL reaction **Plausible**.

On-device check: `logcat -b all | grep -iE "dynamicRangeProfile|dataSpace"` (CamX logs
`StreamConfig`/`ChiStream` with format+dataspace), and compare with the surface's
`ANativeWindow` dataspace via `dumpsys SurfaceFlinger --list` + `dumpsys media.camera`.

---

## 5. Camera extensions and CameraX for API 37

- `vendor_defined_camera_extensions` **ENABLED** (aconfig, cp2a): extension negotiation can now
  carry vendor-defined extension types. `OutputConfiguration.java` newly imports
  `android.hardware.camera2.extension.IOnActiveOutputSurfaceCallback` — the extension session
  gained "active output surface" callbacks. If MIHAL registers a vendor extension library
  (`libmialgoengine`/`com.xiaomi.camhal.*`), a 17 framework can ask it for extension
  capabilities in a new shape. Confidence: **Confirmed** (flag + import), impact **Plausible**.
- CameraX **1.6.0** moved to `CameraPipe` (the Pixel stack) and requires `compileSdk 37` for
  some modules; **1.7.0** (2026-11-18) is current. **1.7.0-alpha02** notes
  "Fixed HAL crashes when using Zero-Shutter Lag (ZSL) while zooming across physical camera
  boundaries on multi-camera devices (b/527782712, b/514757157)" and
  "Fixed … HDR video recording could fail on Samsung …". Neither is peridot-specific, but they
  show CameraX ↔ old-HAL interaction bugs of exactly our shape were being fixed in this window.
  Confidence: **Confirmed** (release notes read).
- If the observed native abort correlates with **`EXTENSION_*` / night-mode** requests, treat
  §5 first; if it correlates with plain preview/video, treat §4 first.

---

## 6. Qualcomm CAMX + Xiaomi MIHAL in public sources

What is actually public (and nothing more):

1. **`camera.xiaomi.so` is routinely binary-patched by custom-ROM device trees**, which proves
   it contains hard checks that break outside stock MIUI/HyperOS:
   - `Inkypen79/device_xiaomi_odin` (`lineage-23.2/extract-files.py`):
     `'vendor/lib64/hw/camera.xiaomi.so': blob_fixup().sig_replace('50 07 00 94 88 16 40 F9', '1F 20 03 D5 88 16 40 F9')`
     — `0x9400_0750` is an AArch64 `BL`; `0xD503201F` is `NOP`. A call is being disabled.
   - `PixelOS-Devices/device_xiaomi_lisa` (`fifteen/extract-files.py`):
     `'vendor/lib64/hw/camera.xiaomi.so': blob_fixup().sig_replace('29 07 00 94', '1F 20 03 D5')`
     — same idea, different offset.
   - `lolipuru/android_device_xiaomi_houji` (`lineage-24.0/extract-files.py`) patches
     `camera.xiaomi.so` at two offsets with byte-exact validation
     ("`Unexpected camera.xiaomi.so data at 0x…`").
   Confidence: **Confirmed** (files read via search snippets). Interpretation ("the patched
   call is a check/abort helper"): **Unverified** — the targets are not resolvable without the
   blob.

2. **MIHAL's public surface is only symbol names**: `mihal::VirtualSession`,
   `com.xiaomi.camhal.overlap.so`, `com.xiaomi.camhal.submodel.camxfrag.so`,
   `com.xiaomi.camhal.submodel.chifrag.so`, `camera.qcom.so`, `com.qti.chi.override.so`
   (from `proprietary-files.txt` of houji/odin/lisa device trees). No source, no headers, no
   public bug tracker. `gh_grep`, GitHub code search and repo search return **zero** hits for
   `mihal::VirtualSession` or `camera.xiaomi.so` internals.
   Confidence: **Confirmed** (absence of public source).

3. **crDroid 13 / peridot camera reports:** I could not retrieve any. Every web-search
   endpoint available to me (websearch tool, DuckDuckGo HTML/Lite, Brave, Bing via curl,
   reddit `.json`) returned 403/429/bot-challenge. `gh_grep` has no crDroid-peridot issue
   content. **I therefore make no claim about existing bug reports** — treat "no known reports"
   as "not observed by me", not as "none exist".
   Confidence: **N/A (access failure, stated explicitly)**.

Whatever `VirtualSession` is internally (logical-camera multiplexer, multi-session wrapper,
or the "virtual camera" used for dual/concurrent capture), the *public* evidence supports only
this: it is a Xiaomi-authored wrapper with fatal internal consistency checks, and custom-ROM
maintainers must neuter calls inside it to make third-party camera use work.

---

## 7. On-device checks that would confirm/deny each item

All read-only; run on the device lane, not by me.

| # | Mechanism | Command | What confirms it |
|---|---|---|---|
| 1 | VNDK filtering active | `getprop ro.board.api_level; getprop ro.vendor.api_level` | empty/0 → 37 tags are **not** filtered → a 37-only tag can reach CAMX |
| 2 | HAL AIDL version | `dumpsys media.camera \| grep -iE "version\|AIDL"`; `logcat -b all \| grep getInterfaceVersion` | provider/device at v2/v3 while framework writes v4 structs |
| 3 | DR profile actually sent | `logcat -b all \| grep -iE "dynamicRangeProfile\|DYNAMIC_RANGE"`; `dumpsys media.camera \| grep -i dynamic` | profile id ≥ 0x2000 or `MAX` in the request |
| 4 | Stream config as seen by HAL | `logcat -b all \| grep -iE "CamX.*StreamConfig\|ChiStream\|streamGroup"` right before abort | format/dataspace/rotation/group in the last `StreamConfig` line |
| 5 | Multi-res / concurrent group | `logcat -b all \| grep -iE "multi-res\|MultiRes\|concurrentGroup"`, `dumpsys media.camera \| grep -i multi` | a stream group with concurrent=true |
| 6 | Rotation/compat override | `dumpsys window \| grep -i "camera compat"`, `logcat -b all \| grep -i CameraCompatibility` | a rotate-and-crop/letterbox treatment for `com.microsoft.appmanager` |
| 7 | App-op denial vs HAL abort | `cmd appops get com.microsoft.appmanager CAMERA`, `logcat \| grep -E "Start camera streaming|revoked"` | if denied → **not** our abort (different failure) |
| 8 | Shared-session path | `ls -l /system_ext/etc/shared_session_config.xml` | file absent → multi-client path excluded |
| 9 | FGS/while-in-use | `dumpsys activity services com.microsoft.appmanager` (look for `isForeground=true`, `foregroundServiceType=camera`) | confirms FGS type camera is actually set |
| 10 | Which camera id | `dumpsys media.camera \| grep -i "Camera.*Device\|open"`, `logcat \| grep -i "CameraService.*open"` | logical vs physical id, and whether it is a Xiaomi "virtual" id (typically ≥ 20 or 1000-series) |

---

## 8. Ranked candidate mechanisms

Ranked by (a) does it explain *a request-time abort deep inside the vendor HAL*, (b) how
specific it is to 16→17, (c) how much source evidence exists. **None of these is proven for
this device.**

1. **Dynamic-range / dataspace mismatch reaching the HAL.**
   Android 17 (i) adds twelve `*_SMPTE_2094_50` profile bits above `MAX` and rewrites the DR
   validation loop (`CameraDeviceClient.cpp:556-590`), (ii) classifies 10-bit profiles in a new
   place (`SessionConfigurationUtils.cpp:333`), and (iii) **stops querying the surface** for
   dataspace/size and uses `OutputConfiguration` values instead
   (`SessionConfigurationUtils.cpp:500-520`, TODO `b/417531963`). An older HAL that receives a
   profile id it does not know, or a 10-bit format paired with an 8-bit/unknown dataspace,
   is a textbook `abort()` in a CAMX/MIHAL stream setup. Independently corroborated as a real
   16→17 break class by CameraX 1.6.0 ("crash on certain Android 17 devices … new dynamic range
   profiles", issue 519796838).
   *Confidence: Strong on the delta + Plausible on causality.*

2. **Multi-resolution / stream-group concurrency semantics are new to the HAL contract.**
   `Stream.concurrentGroup`, `ShutterMsg.streamGroupState`,
   `ANDROID_SCALER_CONCURRENT_MULTI_RESOLUTION_FORMATS`, and the `MULTI_RES_ON_CONCURRENT`
   mode (`OutputConfiguration.java`, `SessionConfigurationUtils.cpp:1022-1050`,
   `AidlCamera3Device.cpp:984`) are all new. Xiaomi's `VirtualSession` is exactly the layer that
   maps a logical stream group onto physical sessions; a group it cannot schedule concurrently
   is a plausible assert site. `multi_resolution_concurrent_readers` is **ENABLED/READ_ONLY**
   in `cp2a`.
   *Confidence: Plausible.*

3. **AIDL v4 struct evolution (`Stream.concurrentGroup`, `HalStream.additionalOptions`) +
   frozen-version downgrade for a v2/v3 HAL.** If any conversion path writes the current
   struct to an older HAL, `configureStreams` succeeds and the first `processCaptureRequest`
   dies — the exact stack shape. Would affect all old vendors, so probably handled; kept high
   because the symptom matches so well and it is trivially checkable (item 2 of §7).
   *Confidence: Plausible-to-unlikely, symptom match: high.*

4. **Per-app `CameraCompatibilityInfo` (rotate-and-crop / letterbox / sensor-orientation
   override) changing the `Stream.rotation` a foreground-service app gets.** New in 17
   (`ICameraService.aidl` signature change; `CameraCompatibilityInfo.java`). A PiP/letterboxed
   FGS app is exactly the population this feature targets. A rotation the HAL never validated
   for that stream size can assert downstream.
   *Confidence: Plausible; needs the `dumpsys window` check.*

5. **`ANDROID_LOGICAL_MULTI_CAMERA_ADDITIONAL_RESULTS` (3.12, logical multi-camera only) +
   stricter physical-camera result accounting.** New request key and new result-validation
   branch (`Camera3OutputUtils.cpp:854-890`). Only fires if the app (or the framework) enables
   it, which requires the key to be in `availableRequestKeys` — an API-36 HAL should not list
   it, and §1.2 should filter it. Ranked here because peridot's HAL *is* a logical
   multi-camera (wide + ultrawide + tele behind one id) and a "follower" physical session is
   precisely a `VirtualSession` concept.
   *Confidence: Plausible but self-limiting (key must be advertised).*

6. **Opening/permission path: per-device `checkOperationForDevice(OP_CAMERA, …, deviceId)` and
   the FGS gate moving to `startCameraStreamingOps()`.** Real 16→17 changes, and they explain
   "FGS alive, camera dies at first frame" — but they produce *denials*, not `abort()`.
   Listed so it can be **excluded** early by check #7.
   *Confidence: Confirmed change, low likelihood of being the abort.*

7. **Vendor-API-level gap itself (not a specific API): `ro.board.api_level` missing or ≥37,
   so 37-only tags/values are not filtered, while the HAL implements nothing from 3.12.**
   Generic envelope for mechanisms 1/2/5; check #1 decides whether the safety net is even
   installed on this build.
   *Confidence: Strong as a precondition; not a mechanism on its own.*

8. **Xiaomi MIHAL fragility per se** — `camera.xiaomi.so` contains calls that custom-ROM trees
   must NOP out (three independent device trees patching it). This is the "why an abort and not
   an error return" explanation, not the trigger.
   *Confidence: Confirmed (patches exist); interpretation Unverified.*

---

## 9. What I explicitly did **not** establish

- No access to the device, no `adb`, no logcat, no tombstone. Every HAL-side statement above is
  an inference from framework code, not from the crash.
- No public source, header, symbol table or issue for `mihal::VirtualSession`; three gh_grep
  queries and all reachable web searches returned nothing.
- No crDroid/Lineage peridot bug reports could be retrieved (all search endpoints blocked:
  403/429/bot-challenge). Absence of report ≠ absence of bug.
- I did not verify that `ro.board.api_level` exists on this vendor image, nor which AIDL
  version `camera.xiaomi.so` reports. Both are one-command checks (§7 items 1–2) and both
  materially change the ranking.
- "Android 17 = CINNAMON_BUN" is taken from AOSP javadoc
  (`OutputConfiguration.java`, API-37 section) — cosmetic, but it fixes the codename for
  future cross-references.

---

### Source index (paths are `android17-release` unless noted)

```
frameworks/av/services/camera/libcameraservice/
  aidl/VndkVersionMetadataTags.h:106-115, 149-158        # API-37 tag lists
  aidl/AidlUtils.cpp:369-401                             # filterVndkKeys
  utils/Utils.cpp:33-47                                  # getVNDKVersion fallback
  utils/SessionConfigurationUtils.cpp:276-360            # DR profile support / 10-bit
  utils/SessionConfigurationUtils.cpp:486-520            # surface query removal
  utils/SessionConfigurationUtils.cpp:1022-1050          # checkMultiResMode
  api2/CameraDeviceClient.cpp:556-590                    # PUBLIC_MAX DR rejection
  api2/CameraDeviceClient.cpp:1313-1345                  # shared stream ids
  device3/Camera3Device.cpp:4238                         # per-request VNDK filter
  device3/Camera3OutputUtils.cpp:191-207, 854-890        # device type inject / physcam results
  device3/aidl/AidlCamera3Device.cpp:984                 # Stream.concurrentGroup
  CameraService.cpp:4488-4500, 4538-4564                 # appops / streaming gate
  common/CameraProviderManager.cpp:2089-2145, 3141-3175  # session query ver / device type

frameworks/av/camera/aidl/android/hardware/{ICameraService,camera2/ICameraDeviceUser}.aidl
frameworks/base/core/java/android/{hardware/camera2/params/OutputConfiguration.java,
                                  content/res/CameraCompatibilityInfo.java}
hardware/interfaces/camera/device/aidl/{Android.bp,android/.../{Stream,HalStream,ShutterMsg,ICameraDevice}.aidl}
hardware/interfaces/camera/metadata/aidl/android/hardware/camera/metadata/InfoDeviceType.aidl
system/media/camera/docs/metadata_definitions.xml:7598-7692, 14496-14535
build/release/aconfig/cp2a/com.android.internal.camera.flags/*_flag_values.textproto
build/release/release_config_map.textproto                      # aosp_current -> cp2a
```

Community sources: `Inkypen79/device_xiaomi_odin@lineage-23.2/extract-files.py`,
`PixelOS-Devices/device_xiaomi_lisa@fifteen/extract-files.py`,
`lolipuru/android_device_xiaomi_houji@lineage-24.0/extract-files.py` +
`proprietary-files.txt`.
Official: `developer.android.com/about/versions/17/{behavior-changes-all,behavior-changes-17,features}`,
`developer.android.com/jetpack/androidx/releases/camera` (1.6.0, 1.7.0 entries).
