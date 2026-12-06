# Link to Windows / Phone Link "phone as camera" — desk research

> **CORRECTION (2026-12-05, добавлено директором после сверки с устройством).**
> Утверждение этого отчёта (§1), что код камеры живёт в **отдельном пакете**
> `com.microsoft.mmx.agents.camera`, **не подтвердилось** на исследованном устройстве.
> По манифесту APK `com.microsoft.appmanager` 1.26102.152.0 камера — **внутренние
> компоненты самого `com.microsoft.appmanager`** (namespace `com.microsoft.mmx.agents.camera`):
> `...camera.ui.views.CameraStreamActivity`,
> `...camera.foregroundservice.CameraStreamForegroundService` (FGS type `camera`, 0x40),
> `...camera.CameraStreamService`, `...camera.contentprovider.CameraExtensionsContentProvider`.
> Стектрейс падения тоже принадлежит `com.microsoft.appmanager` (PID основного процесса).
> Остальные утверждения отчёта — desk-only и помечены своей уверенностью; данные о
> разрешениях/FGS/camera-id в §1–2 этого файла следует читать вместе с
> `permission_analysis.md` и `camera_framework.md`, где они сняты с устройства.

Scope: desk research only (web, GitHub API, GitHub code search, vendor docs).
No device was touched, no adb, no state changed. The tombstone quoted in the task
brief is treated as **device evidence supplied by another lane**, not as a finding
of this document; it is cited only where it is compared against desk evidence.

Date of research: 2026-12-05. Target context: crDroid 13.0-BETA, Android 17 (SDK 37),
Xiaomi peridot (POCO F6, SM8635), KernelSU, app `com.microsoft.appmanager`.

## Evidence labels used below

| Label | Meaning |
|---|---|
| **CONFIRMED FACT** | Stated by the vendor (Microsoft / Google / Android docs) or directly readable in an official artifact. |
| **SUPPORTED INFERENCE** | Conclusion drawn from confirmed facts + platform rules; not directly observed. |
| **COMMUNITY LEAD** | A single third-party source (reverse-engineering repo, module, blog). Plausible, not independently verified. |
| **UNKNOWN / NO PUBLIC SOURCE** | Nothing public found. Explicitly not invented. |

## Research-environment caveat (affects Q3 especially)

General web search was **not usable** from this environment: DuckDuckGo (HTML/lite),
Brave, Startpage, Ecosia, Mojeek, Yandex, Searx returned 403/429/CAPTCHA, Bing HTML/RSS
returned unrelated results, `r.jina.ai` returned HTTP 451, Reddit (www/api/old) returned
403. What *did* work and was used: direct fetches of vendor docs, the GitHub REST API
(issues/repos/trees), GitHub code search (`gh_grep`), `news.google.com` RSS, and the
Stack Exchange API. Therefore "no public source found" below means *not found through
these indexes*, not "does not exist".

---

## Q1. Which Android app(s)/components implement phone-as-webcam

### 1.1 Package structure

| Claim | Confidence | Source |
|---|---|---|
| `com.microsoft.appmanager` is the phone-side app of Microsoft Phone Link ("Link to Windows" on Android). | **CONFIRMED FACT** | https://support.microsoft.com/en-us/windows/apps/phonelink/phone-link-requirements-and-setup ; https://apkpure.com/link-to-windows/com.microsoft.appmanager |
| The **camera stream is owned by a separate package**, `com.microsoft.mmx.agents.camera`, not by the `com.microsoft.appmanager` UI itself. Classes named in live logcat: `…ui.views.CameraStreamActivity`, `…foregroundservice.CameraStreamForegroundService`, `…ui.views.StreamConnectedFragment.showEffectsDialog`. | **COMMUNITY LEAD** (single repo; author states "observed in live logcat"; not independently reproduced) | https://github.com/JObersi10/mac-phone-link/blob/main/docs/FINDINGS.md (section «"Phone as webcam" feature — CONFIRMED from live webcam logcat») |
| The `com.microsoft.mmx` namespace is genuinely Microsoft's (their Cross Device SDK is published as Maven group `com.microsoft.mmx`, e.g. `com.microsoft.mmx:crossdevicesdk-continuity`), so an `agents.camera` package in that namespace is plausible as a Microsoft "MMX agent". | **SUPPORTED INFERENCE** (namespace confirmed, the specific `agents.camera` package not) | https://github.com/microsoft/Windows-Cross-Device (build.gradle.kts: `mavenGroupId = "com.microsoft.mmx"`), https://github.com/microsoft/Windows-Cross-Device/blob/main/continuity/README.md |
| Whether the camera agent runs in a **separate OS process** (`:camera`, `:remotecamera`, or a process of its own package). | **UNKNOWN** — no public source names the process. A separate package *implies* a separate process by default (`android:process` not observed), but this is not evidence of the actual manifest. | — |
| Existence of "CameraShare" / "Windows Camera" style Android component names. | **UNKNOWN** — code search for `CameraShare`, `PhoneLinkCamera`, `remotecamera` in public repos returned only unrelated projects (LG Connect SDK, ZoneMinder, Teams JS `remoteCamera`). | gh_grep queries, 2026-12-05 |
| "Cross Device" on the **Windows** side = the Store package **Cross Device Experience Host (CDEH)**, required for the camera feature. This is *not* an Android component. | **CONFIRMED FACT** | https://blogs.windows.com/windows-insider/2024/02/29/ability-to-use-a-mobile-devices-camera-as-a-webcam-on-your-pc-begins-rolling-out-to-windows-insiders/ ("Your PC will get a Cross Device Experience Host update in the Microsoft Store") |
| Microsoft's open-source `crossdeviceextender` / Continuity SDK is about **app-context handoff**, not camera — it must not be conflated with the camera path. | **CONFIRMED FACT** (repo scope) | https://github.com/microsoft/Windows-Cross-Device (README, `continuity/README.md`) |

### 1.2 Foreground-service type

| Claim | Confidence | Source |
|---|---|---|
| A service named `CameraStreamForegroundService` exists in the camera agent. | **COMMUNITY LEAD** | mac-phone-link `docs/FINDINGS.md` |
| Its declared `android:foregroundServiceType` value (camera / connectedDevice / dataSync / combination). | **UNKNOWN** — no public manifest dump found; apkpure/apkcombo pages expose description+permissions summaries only, not `<service>` attributes. | — |
| If the service continues camera capture while the app is not in the foreground, Android **requires** `foregroundServiceType="camera"` + `FOREGROUND_SERVICE_CAMERA` + granted `CAMERA`; a `camera`-typed FGS is the *only* sanctioned way to keep using the camera from the background. | **CONFIRMED FACT** (platform rule) | https://developer.android.com/develop/background-work/services/fgs/service-types (section "Camera": "Continue to access the camera from the background, such as video chat apps that allow for multitasking.") |
| Therefore the service most plausibly declares `camera` (possibly together with `connectedDevice`/`dataSync` for the transport). | **SUPPORTED INFERENCE**, not observed | — |

### 1.3 Permissions

| Claim | Confidence | Source |
|---|---|---|
| `CAMERA` runtime permission is required and is granted via the normal runtime prompt; Microsoft's own troubleshooting text: "go to your phone's Settings, find Link to Windows in the list of apps, and ensure camera permissions are turned on". | **CONFIRMED FACT** (vendor text) | https://support.microsoft.com/en-gb/windows/apps/phonelink/use-your-mobile-device-s-camera |
| `FOREGROUND_SERVICE` + `FOREGROUND_SERVICE_CAMERA` must be declared for a `camera`-typed FGS on Android 14+. | **CONFIRMED FACT** (platform rule; declaration by this app is inference) | https://developer.android.com/develop/background-work/services/fgs/service-types |
| `POST_NOTIFICATIONS` is required on Android 13+ for the FGS notification; Microsoft documents the notification permission as part of linking. | **CONFIRMED FACT** (requirement) / **INFERENCE** (that the camera service relies on it) | https://support.microsoft.com/en-us/windows/apps/phonelink/phone-link-requirements-and-setup ("Android 13 introduces a runtime notification permission") |
| Whether the camera FGS also needs `FOREGROUND_SERVICE_CONNECTED_DEVICE` (network/companion transport) — plausible if the service type is combined. | **UNKNOWN** | — |

### 1.4 While-in-use camera permission

**CONFIRMED FACT** that `CAMERA` is a while-in-use permission and that this constrains
service creation — see Q5.4 for the exact platform wording and the logcat string.

---

## Q2. Camera API, camera id, stream configuration

| Claim | Confidence | Source |
|---|---|---|
| Encoding is **H.264** (`mime = "video/avc"`, codec input `video/raw`) through the Qualcomm hardware encoder `c2.qti.avc.encoder` (software fallback `c2.android.avc.encoder`), `bitrate-mode = 1` (VBR), observed ladder ≈1 Mbps / ≈2 Mbps with a high max ceiling. The camera stream reuses the same codec/transport as screen mirroring. | **COMMUNITY LEAD** (observed in logcat per author) | https://github.com/JObersi10/mac-phone-link/blob/main/docs/FINDINGS.md |
| Which camera API: **Camera2 vs CameraX vs vendor SDK — no public source states it.** The only public evidence is the encoder path (an app-level `MediaCodec` surface), which is compatible with either Camera2 directly or CameraX (which sits on Camera2). | **UNKNOWN** | — |
| Which camera **id** is opened for webcam mode (e.g. `"0"` rear / `"1"` front), and whether a logical multi-camera or a concurrent pair is opened. | **UNKNOWN** — nothing public. Vendor documentation does not describe the phone-side capture device. | — |
| The feature **does** support switching between front and back camera and pausing the stream, i.e. at least two distinct camera devices are used, presumably one at a time. | **CONFIRMED FACT** (feature description) | https://blogs.windows.com/windows-insider/2024/02/29/ability-to-use-a-mobile-devices-camera-as-a-webcam-on-your-pc-begins-rolling-out-to-windows-insiders/ ("switch between front and back camera, pausing the stream during interruptions") |
| Resolution / fps / capture format / dynamic-range profile (HLG, HDR10, `DynamicRangeProfiles`) of the phone-side stream. | **UNKNOWN** — no public spec. Marketing text claims phone "effects, such as HDR, full set of pixel resolution" are available, which is a marketing claim, not a stream configuration. | https://maketecheasier.com/use-android-as-webcam/ (**third-party how-to**, not a spec) |
| Because the pipeline is `camera → encoder surface → Nano/H.264 channel`, the phone-side session is a normal Camera2-style session with a `MediaCodec` input surface, and the PC side re-publishes it as a virtual camera (Windows: CDEH; macOS analogue: `CMIOExtension`). | **SUPPORTED INFERENCE** | mac-phone-link `docs/FINDINGS.md`, `docs/WINDOWS_COMPONENTS.md` (`YourPhone.ScreenMirroring.*`, `LibNanoAPI.dll`, "the camera feature reuses this path") |

> Note: the tombstone in the brief (`mihal::VirtualSession::processRequest →
> mihal::VirtualCamera::processCaptureRequest → … CameraDeviceSession::processOneCaptureRequest`
> in `/odm/lib64/hw/camera.xiaomi.so`) is **device evidence** for a *vendor-side* "virtual
> session" path, not evidence about which public API the app calls. No public documentation
> of `mihal`/`VirtualSession` was found; code search for `mihal::` returns nothing.

---

## Q3. Known bug reports / community threads (2025–2026)

### 3.1 Direct reports of "Phone Link camera crashes on Android 15/16/17 or on custom ROMs"

**NO PUBLIC SOURCE FOUND.** Specifically, the following indexes were queried on
2026-12-05 and returned nothing matching:

- GitHub issue search (`"link to windows" camera crash`, `"appmanager" camera android`,
  `"com.microsoft.appmanager"`, `CrossDevice camera webcam phone`) — results were either
  unrelated or about other features (clipboard, notifications, icon packs).
- `microsoft/Windows-Cross-Device` issue tracker — **0 issues mention camera** (30 latest
  issues reviewed; all continuity/notification SDK work).
- Google News RSS (`"phone link" camera bug`, `"link to windows" camera not working`,
  `"phone link" "connected camera" problem`, `phone link webcam android xiaomi crash`) —
  only how-to and feature-coverage articles, **no bug/outage coverage**.
- Stack Exchange API (`android.stackexchange.com`, "link to windows camera") — irrelevant hits.
- Windows Latest / PiunikaWeb / MakeTechEasier site search — how-to content only.

Interpretation (**SUPPORTED INFERENCE**): a *device-specific* crash of the camera feature
on a custom ROM is not a widely reported issue; there is no known public bug thread to
compare the tombstone against. Absence of reports is weak evidence that this is not a
generic Microsoft-side regression.

### 3.2 Closest public artifacts (related, not the same bug)

| Artifact | Why it matters | Confidence |
|---|---|---|
| `LtwUnlock` (LSPosed module, `io.github.mqmqgo.ltwunlock`, target `com.microsoft.appmanager`): makes Link to Windows work on *unsupported ROMs*; its three stated functions are (a) enable generic clipboard listening in LTW, (b) allow LTW through `ClipboardService`'s background-focus check, (c) **stop the system from freezing the LTW process ("fixes background disconnects and sync delays")**. Tested on Flyme. | Public evidence that LTW on non-OEM ROMs suffers from **background/keep-alive breakage** and that ROM-vendor integration differences are a real failure class for this app. It does **not** cover the camera. | **COMMUNITY LEAD** — https://github.com/Xposed-Modules-Repo/submission/issues/2243 ; https://github.com/MQMQgo/LtwUnlock |
| Xiaomi device trees patch `vendor/lib64/hw/camera.xiaomi.so` with blob fixups, e.g. `sig_replace('29 07 00 94', '1F 20 03 D5')` (a `bl` turned into `nop`), plus `camera.qcom.so` / `com.qti.chi.override.so` fixes, across many Xiaomi targets (lisa, haydn, odin, marble, apollon). | Shows that the Xiaomi CAMX override (`camera.xiaomi.so`) is a **known source of custom-ROM camera breakage**, commonly worked around by binary patching a call out of it. Directly relevant context for an abort inside that library. | **CONFIRMED FACT** as repository content — https://github.com/LineageOS/android_device_xiaomi_lisa/blob/lineage-23.2/extract-files.py , https://github.com/Inkypen79/device_xiaomi_odin/blob/lineage-23.2/extract-files.py , https://github.com/lolipuru/android_device_xiaomi_houji/blob/lineage-24.0/extract-files.py |

### 3.3 Error strings people report

No thread was found that quotes an error for *this* feature, so the following separates
documented constants from folklore:

| String | Status |
|---|---|
| `ERROR_CAMERA_IN_USE` (1), `ERROR_MAX_CAMERAS_IN_USE` (2), `ERROR_CAMERA_DISABLED` (3), `ERROR_CAMERA_DEVICE` (4), `ERROR_CAMERA_SERVICE` (5) | **CONFIRMED FACT** — documented `CameraDevice.StateCallback` error codes, with meanings ("camera device is in use already", "fatal error … needs to be re-opened", "too many other open camera devices"). https://developer.android.com/reference/android/hardware/camera2/CameraDevice.StateCallback |
| Logcat: `Foreground service started from background can not have location/camera/microphone access: service SERVICE_NAME` | **CONFIRMED FACT** — documented platform log line. https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start |
| `CAMERA_DISCONNECTED` | **UNVERIFIED** — a camera-service/HAL-level code string, not part of the public app-facing API; not verified in this pass (would need AOSP `CameraService` sources). |
| `Session has been closed`, `Camera is in use` (as user-facing text) | **UNVERIFIED** — commonly seen in app logs across camera apps, but no source ties them to Link to Windows. |

### 3.4 Workarounds

| Workaround | Status |
|---|---|
| Check/toggle **camera permission** for Link to Windows, then press "refresh" in the PC-side popup window ("If the stream doesn't resume automatically, click the button within the new window to refresh"). | **CONFIRMED FACT** (Microsoft's own troubleshooting text) — https://support.microsoft.com/en-gb/windows/apps/phonelink/use-your-mobile-device-s-camera |
| Toggle **Use as connected camera** off/on on the PC, or re-select the camera inside the PC app. | **CONFIRMED FACT** (documented UI) — https://support.microsoft.com/en-au/windows/apps/phonelink/manage-mobile-devices-in-windows |
| "Clear app data", "revoke camera permission", "reboot the phone" as a fix for the crash on retry. | **NO PUBLIC SOURCE FOUND** — these are generic Android remedies; nothing documents them for this feature. Treat as folklore until tested. |

---

## Q4. Does the service survive the camera UI death, and what happens on retry

### 4.1 Why a foreground service can outlive the UI

| Claim | Confidence | Source |
|---|---|---|
| A foreground service is the platform mechanism for work that must continue while the user is not interacting with the app; it is defined as an operation "noticeable to the user" that runs with a status-bar notification, i.e. it is *not* tied to an Activity's lifetime. | **CONFIRMED FACT** | https://developer.android.com/develop/background-work/services/fgs |
| Killing/finishing the camera Activity does not, by itself, stop a service in the same or another process; the process hosting a *running* FGS is treated as a high-priority (foreground) process by the LMK. | **SUPPORTED INFERENCE** from platform process-priority rules | https://developer.android.com/guide/components/activities/process-lifecycle |
| If the camera service lives in the separate `com.microsoft.mmx.agents.camera` package/process (per Q1), a crash of the `com.microsoft.appmanager` UI process would leave the agent's FGS **and its camera client** alive. This is the most plausible explanation for "UI crashes, FGS keeps running". | **SUPPORTED INFERENCE** (structure from a community lead + platform semantics) | — |
| The exact Microsoft design (sticky vs non-sticky service, explicit keep-alive, watchdog that restarts the activity) is | **UNKNOWN** | — |

### 4.2 What happens to the camera session on retry

| Claim | Confidence | Source |
|---|---|---|
| Android allows **one client per camera device** by default; a second `openCamera` while the first client still holds the device fails with `ERROR_CAMERA_IN_USE` ("the camera device is in use already … due to the camera being used by a higher-priority camera API client"), and `onDisconnected` may fire for the loser. Re-use requires the previous client to `close()` first, or `onClosed` to have fired. | **CONFIRMED FACT** (API contract) | https://developer.android.com/reference/android/hardware/camera2/CameraDevice.StateCallback ; https://developer.android.com/reference/android/hardware/camera2/CameraDevice (close(): "Once the device has fully shut down, the StateCallback.onClosed callback will be called, and the camera is free to be re-opened") |
| Therefore a retry that opens the camera while a stale session from the previous attempt is still held (because its FGS survived) can present as: open fails immediately (`ERROR_CAMERA_IN_USE` / `ERROR_MAX_CAMERAS_IN_USE`), or the *old* client is disconnected by the new open, or the vendor HAL asserts when a second session is created on a device whose "virtual session" state machine expects a single session. | **SUPPORTED INFERENCE** — consistent with the "first attempt works, later attempts abort" symptom, but not proven for this app | platform docs above |
| Whether the app **intentionally reuses** a stale session or does a **double-open** (open-new-before-close-old) on retry. | **UNKNOWN** — no public source; this is exactly what a logcat/tombstone pair would show. | — |
| Android 14+ adds a second, independent failure route for retries: creating a `camera`-typed FGS while the app is in the background throws `SecurityException`, because a while-in-use permission "only has that permission while it's in the foreground". On Android ≤13 the service was created but its camera access was silently restricted, failing later at first use. | **CONFIRMED FACT** (platform behavior) | https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start |

---

## Q5. Microsoft-documented requirements and platform restrictions

### 5.1 Published requirements (note the drift between pages)

| Source (date) | PC | Android | Link to Windows app |
|---|---|---|---|
| "Use your mobile device's camera" (current page, fetched 2026-12-05) | Windows 11 or later | **Android 10 or later** | **1.24022.0 or later** |
| "Manage Mobile devices in Windows" (current page) | Windows 11 | Android 10 or later | **1.23112.189 or later** (for the manage-device feature) |
| Windows Insider blog announcing the feature (2024-02-29) | Windows 11 | **Android 9.0+** | **1.24012** or greater (BETA), plus **Cross Device Experience Host** from the Microsoft Store |
| "Phone Link requirements and setup" (general app) | Windows 10 Oct-2022+ / Windows 11 | Android 10 or later | — |

Sources: https://support.microsoft.com/en-gb/windows/apps/phonelink/use-your-mobile-device-s-camera ;
https://support.microsoft.com/en-au/windows/apps/phonelink/manage-mobile-devices-in-windows ;
https://blogs.windows.com/windows-insider/2024/02/29/ability-to-use-a-mobile-devices-camera-as-a-webcam-on-your-pc-begins-rolling-out-to-windows-insiders/ ;
https://support.microsoft.com/en-us/windows/apps/phonelink/phone-link-requirements-and-setup

A third-party how-to states "Android 8.0 and higher"
(https://maketecheasier.com/use-android-as-webcam/) — **conflicts with all Microsoft
pages**; treat the Microsoft numbers as authoritative and that article as unreliable.

**Nothing in Microsoft's documentation mentions custom ROMs, AOSP/crDroid, or
KernelSU/root.** No Microsoft statement about behaviour on non-OEM firmware was found
(**NO PUBLIC SOURCE FOUND**). The only public artifact addressing that gap is the
third-party `LtwUnlock` module (Q3.2), which asserts LTW needs ROM-specific help.

### 5.2 Feature enablement path (for on-device cross-check)

**CONFIRMED FACT**: PC side is `Settings → Bluetooth & devices → Mobile devices → (device)
→ "Use as connected camera"`; the phone side prompts for camera permission and shows a
"Tap to start camera stream" notification per session; front/back switch and pause/resume
are phone-side controls. Sources: the two support pages above + the blog + the how-to
(https://maketecheasier.com/use-android-as-webcam/, third-party but consistent with MS
text about the permission prompt).

### 5.3 "Camera while-in-use" when the app is in the background but its FGS runs

**CONFIRMED FACT**, exact platform wording (Android docs):

- "if an app wants to launch a foreground service that needs *while-in-use* permissions
  (for example, body sensor, camera, microphone, or location permissions), it cannot
  *create* the service while the app is in the background, even if the app falls into one
  of the exemptions from background start restrictions."
- "if your app is in the background, and it tries to create a foreground service of type
  camera, location, or microphone, the system sees that your app doesn't *currently* have
  the required permissions, and it throws a `SecurityException`."
- "On versions of Android lower than Android 14 … the system would let you create the
  service, but the service wouldn't have access to the needed resources, and if it tried
  to use them, you'd get an exception."
- `PermissionChecker.checkSelfPermission` returns `PERMISSION_GRANTED` even in the
  background — it cannot be used to pre-check this.
- Diagnostic log line: `Foreground service started from background can not have
  location/camera/microphone access: service SERVICE_NAME`.
- Exemptions that *do* allow camera access from a background-started service: started by a
  system component, from an app widget, from a notification interaction, as a
  `PendingIntent` sent from another visible app, by a device-owner DPC, by a
  `VoiceInteractionService`, or by an app holding `START_ACTIVITIES_FROM_BACKGROUND`.

Sources: https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start ,
https://developer.android.com/develop/background-work/services/fgs/service-types

**SUPPORTED INFERENCE for this bug**: a PC-initiated "start camera" request arrives while
the phone app has no visible Activity. If the camera agent starts its `camera`-typed FGS at
that moment, Android 14+ throws `SecurityException` (app-side crash/abort path) — and the
*already running* FGS from the previous attempt is untouched, which matches "crash on
subsequent attempts, old service still alive". Note the "started by a notification
interaction" exemption: the documented flow is exactly a "Tap to start camera stream"
notification, so a *user-tapped* start is exempt while an automatic retry is not.

---

## Synthesis — ranked hypotheses (desk evidence only)

| # | Hypothesis | Support | Against / gap |
|---|---|---|---|
| H1 | Vendor HAL abort on a *second* session: the Xiaomi CAMX override (`camera.xiaomi.so`, `mihal::VirtualSession`) asserts when a new capture request arrives on a device state that the HAL considers already owned by a stale "virtual session" from attempt #1. | Device evidence (tombstone) + the fact that custom-ROM trees routinely patch this exact library (Q3.2) + one-client-per-camera semantics (Q4.2). | No public bug thread; `mihal` is undocumented publicly; cannot be confirmed by desk research. |
| H2 | Foreground-service/permission failure on retry: retry starts a `camera`-typed FGS while the app is background → `SecurityException` on Android 14+, or silent no-camera-access on ≤13 → later exception/abort. Leaves the first FGS running. | Documented platform behavior (Q5.3), matches "first time OK, later attempts crash". | Would normally surface as a Java `SecurityException` in the app process, not a native abort in the camera provider — the tombstone argues for H1 unless the app's error handling escalates. |
| H3 | Stale-client double-open: retry opens the camera before the previous `CameraDevice` is closed; `ERROR_CAMERA_IN_USE` / `onDisconnected`, and the app treats it as fatal. | Documented API contract (Q4.2). | Same objection as H2 — a clean Camera2 error, not necessarily a HAL abort. |
| H4 | Simple app-side regression in the camera agent on Android 17/SDK 37 (behaviour change in the platform or in CDEH protocol). | Nothing public. | No reports found; would need a stock-ROM A/B test. |

The tombstone makes **H1 the leading hypothesis**, but H2/H3 are the mechanisms that best
explain *why the first attempt differs from the rest* (state left behind by a surviving FGS).

---

## What would confirm / refute this on-device (read-only)

All items below are observational; none changes state.

1. **Component/process truth** — `dumpsys package com.microsoft.mmx.agents.camera` and
   `dumpsys package com.microsoft.appmanager`: confirm the package exists, list
   `Activity`/`Service` names, `android:process`, `foregroundServiceType`, and declared
   permissions. This alone converts most of Q1 from COMMUNITY LEAD to fact (and would
   refute the `agents.camera` claim if the package is absent — then the camera code lives
   inside `com.microsoft.appmanager`).
2. **FGS survival** — `dumpsys activity services com.microsoft.mmx.agents.camera` (and
   `... appmanager`), plus `dumpsys activity processes | grep -i appmanager`: is the
   `CameraStreamForegroundService` still `isForeground=true` after the crash, in which
   process, and since when (start time vs crash time).
3. **Permission/app-op state at crash time** — `cmd appops get com.microsoft.mmx.agents.camera CAMERA`
   and `dumpsys package … | grep -A3 CAMERA`: mode `allow` vs `foreground` (while-in-use),
   and whether the app-op was `ignore`/`deny` during the failing run.
4. **Who holds the camera** — `dumpsys media.camera`: active client list, camera id(s) in
   use, conflicting clients, and the `Device … active` / `torch` state. Confirms or refutes
   "one client per camera" and identifies the id opened for webcam mode (Q2).
5. **Was a second open attempted while the first was open** — logcat around the crash,
   tags `CameraService`, `Camera2-*`, `CameraManager`, `CameraDeviceState`,
   `MediaCodec`, `ACodec`, plus the exact line
   `Foreground service started from background can not have location/camera/microphone access:`.
6. **Was the FGS started from background?** — the presence/absence of
   `ForegroundServiceStartNotAllowedException` / `SecurityException` in the app's crash
   buffer (`dumpsys dropbox --print data_app_crash` / `data_app_anr`) separates H2 from H1.
7. **HAL session identity** — in the tombstone, whether the aborting thread's session is the
   *same* session id as the first successful attempt (stale) or a *new* one (double-open).
   Symbolizing `mihal::VirtualSession` frames against the exact `camera.xiaomi.so` build on
   this ROM would confirm which vendor state machine aborted.
8. **Camera id / concurrent capability** — `dumpsys media.camera` + `cmd media.camera
   …` help output (read-only listing): does the device advertise
   `getConcurrentCameraIds`, and is the webcam stream on a logical camera with physical
   ids? Answers the open half of Q2.
9. **Reproduce after a clean teardown** — force-stop the agent package *between* attempts
   (state change, so out of scope for the read-only lane) — if retry then succeeds, H3
   (stale session) is confirmed; if retry still aborts, H1/H4 dominate.
10. **ROM dependency check** — compare the same app version on stock HyperOS (if a dump is
    available elsewhere) vs crDroid; a stock-only success + crDroid-only abort points at
    the vendor HAL/ROM integration rather than the app.

---

## Source index

| # | URL | Used for |
|---|---|---|
| 1 | https://support.microsoft.com/en-gb/windows/apps/phonelink/use-your-mobile-device-s-camera | Q1.3, Q3.4, Q5.1, Q5.2 |
| 2 | https://support.microsoft.com/en-au/windows/apps/phonelink/manage-mobile-devices-in-windows | Q3.4, Q5.1, Q5.2 |
| 3 | https://support.microsoft.com/en-us/windows/apps/phonelink/phone-link-requirements-and-setup | Q1.3, Q5.1 |
| 4 | https://blogs.windows.com/windows-insider/2024/02/29/ability-to-use-a-mobile-devices-camera-as-a-webcam-on-your-pc-begins-rolling-out-to-windows-insiders/ | Q1.1 (CDEH), Q2 (front/back), Q5.1 |
| 5 | https://github.com/JObersi10/mac-phone-link/blob/main/docs/FINDINGS.md | Q1.1, Q2 (H.264/MediaCodec), Q4 |
| 6 | https://github.com/JObersi10/mac-phone-link/blob/main/docs/WINDOWS_COMPONENTS.md | Q1.1, Q2 (transport, CDEH media path) |
| 7 | https://github.com/microsoft/Windows-Cross-Device (+ `continuity/README.md`, `build.gradle.kts`) | Q1.1 (`com.microsoft.mmx` namespace; SDK scope) |
| 8 | https://github.com/Xposed-Modules-Repo/submission/issues/2243 ; https://github.com/MQMQgo/LtwUnlock | Q3.2 (custom-ROM support gap, keep-alive) |
| 9 | https://github.com/LineageOS/android_device_xiaomi_lisa/blob/lineage-23.2/extract-files.py ; https://github.com/Inkypen79/device_xiaomi_odin/blob/lineage-23.2/extract-files.py ; https://github.com/lolipuru/android_device_xiaomi_houji/blob/lineage-24.0/extract-files.py | Q3.2 (`camera.xiaomi.so` binary patching) |
| 10 | https://developer.android.com/develop/background-work/services/fgs/service-types | Q1.2, Q1.3, Q5.3 |
| 11 | https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start | Q4.2, Q5.3 (SecurityException; logcat line) |
| 12 | https://developer.android.com/develop/background-work/services/fgs | Q4.1 |
| 13 | https://developer.android.com/reference/android/hardware/camera2/CameraDevice.StateCallback | Q3.3, Q4.2 |
| 14 | https://developer.android.com/reference/android/hardware/camera2/CameraDevice | Q4.2 (`close()`/`onClosed`) |
| 15 | https://developer.android.com/guide/components/activities/process-lifecycle | Q4.1 |
| 16 | https://apkpure.com/link-to-windows/com.microsoft.appmanager | Q1.1 (package identity, feature list — camera not mentioned) |
| 17 | https://maketecheasier.com/use-android-as-webcam/ | Q5.2 flow; **third-party**, version claim contradicts MS (noted) |
