# Timeline — сбой Link to Windows (com.microsoft.appmanager) при использовании камеры

Время — локальное время устройства (MSK, +03:00). Источники помечены:
`[lc]` — logcat (bufffer `all`/`crash`), `[ev]` — cameraserver event log внутри `dumpsys media.camera`,
`[ts]` — tombstone, `[app]` — лог приложения `/data/data/.../files/yourphonecompanion.log`,
`[pkg]` — `dumpsys package`, `[apk]` — статический разбор APK.

## 0. Контекст

| | |
|---|---|
| Устройство | Xiaomi POCO F6 (`24069PC21G`, `peridot`, SM8635/pineapple) |
| Система | crDroid 13.0-BETA, `v13.0-BETA-20261002`, Android 17 (SDK 37), сборка `CP2A.260605.016`, `user` |
| Vendor | от HyperOS Android 16: `POCO/peridot_global/peridot:16/BP2A.250605.031.A3/OS3.0.6.0.WNPMIXM`, SPL 2026-02-01 |
| Ядро | `6.1.174-g0edbd843260b` aarch64 |
| Root | KernelSU `ksud 3.4.0`, `adb shell` уже `uid=0` (`context=u:r:ksu:s0`) |
| Приложение | `com.microsoft.appmanager` 1.26102.152.0 (versionCode 8380604), `targetSdk 36`, `minSdk 29` |
| Установлено / обновлено | 2026-09-16 20:30 / **2026-11-19 20:12** `[pkg]` |
| Boot | 2026-11-27 05:53 |

## 1. Первые зафиксированные падения — 12-01

| Время | Событие | Источник |
|---|---|---|
| 13:18:45.788 | `FATAL EXCEPTION: main`, PID 6168, `UnsupportedOperationException`, стек `getCameraFace` ← `getCameraIdsForCameraFace` ← `getCameraThatSupportsMode` ← `openInitialCamera` ← `initializeCameraAsync` ← `StreamConnectingViewModel.setupStream` ← `onStartView` ← `CameraStreamContent` | `[lc]` |
| 13:18:45.788 | `ActivityManager` фиксирует `am_crash` того же PID (событие в буфере `events` сохранилось) | `[lc]` |
| 13:20:26.015 | Повтор: тот же `UnsupportedOperationException`, тот же стек, PID 10685 | `[lc]` |

Камера (`cameraIdList`/`getCameraCharacteristics`) при этом **не открывалась**: в
`[ev]` за 12-01 нет ни одного `CONNECT ... com.microsoft.appmanager`. То есть падение
происходит на этапе **перечисления камер**, до `openCamera()`.

## 2. Отдельное событие 12-01 17:33 — падение camera provider (НЕ приложение)

| Время | Событие | Источник |
|---|---|---|
| 17:33:08 | `CONNECT device 4 client for package com.brave.browser (PID 7038)` | `[ev]` |
| 17:33:08.842 | `SIGABRT` в `/odm/bin/hw/vendor.qti.camera.provider-service_64`, pid 1542, uptime 0 s; стек: `abort` ← `mihal::VirtualSession::processRequest` ← `mihal::VirtualCamera::processCaptureRequest` ← `processCaptureRequest_` ← `camx.device-impl.so::CameraDeviceSession::processOneCaptureRequest` | `[ts]` tombstone_02 |
| 17:33:09 | `REMOVE device 0..7, reason: (Device status changed from 1 to 0)` | `[ev]` |
| 17:33:12 | `ADD device 0..7` — provider поднялся заново | `[ev]` |
| 17:33:13+ | Brave повторно `CONNECT device 0`, затем `device 1` | `[ev]` |
| — | `persist.vendor.camera.provider.restart.time = 1796135589` (epoch → 2026-12-01) | props |

Это **другая** неисправность (native, в vendor HAL), но она показывает, что на этой
сборке логические/виртуальные камеры (`device 4`, `logical_camera_type=7`) способны
уронить camera provider целиком. К крашу Link to Windows она отношения не имеет —
там падение Java-исключением до открытия камеры.

## 3. Попытка 12-05 18:50 — обмен метаданными работает

| Время | Событие | Источник |
|---|---|---|
| 18:50:55.79 | ПК через Nano/SignalR отправляет `CameraStream.SendDeviceRequest`, route `/DeviceResourceManager`, path `/camerametadata`, тип SYNC | `[app]` |
| 18:50:55.79 | Телефон отвечает: `HandleIncomingDeviceResourceRequestActivity` `/camerametadata` → `SUCCESS`, ответ отправлен (`SendDeviceResourceRequestResponseActivity`) | `[app]` |

Вывод: транспорт и согласование метаданных живы; сбой возникает позже — при
открытии экрана камеры.

## 4. Воспроизведение 12-05 19:42 (по просьбе владельца)

| Время | Событие | Источник |
|---|---|---|
| 19:42:14.77–15.21 | Пользователь открывает камеру в Phone Link; UI-транзишн | `[lc]` |
| 19:42:15.217 | `wm_create_activity: com.microsoft.appmanager/.deeplink.ExternalRedirectActivity` (действие `com.microsoft.appmanager.action.REDIRECT`) | `[lc]` |
| 19:42:15.248 | `wm_create_activity: com.microsoft.mmx.agents.camera.ui.views.CameraStreamActivity` | `[lc]` |
| 19:42:15.281 / .285 / .291 | `onCreate` → `onStart` → `onResume` (тот же процесс, PID 12201) | `[lc]` |
| 19:42:15.292 | `ActivityManager: Background started FGS: Allowed ... cmp=com.microsoft.appmanager/com.microsoft.mmx.agents.camera.foregroundservice.CameraStreamForegroundService ... uidState: TOP` | `[lc]` |
| 19:42:15.307 | `CameraManagerGlobal: Connecting to camera service` | `[lc]` |
| **19:42:15.332** | `FATAL EXCEPTION: main` PID 12201, `java.lang.UnsupportedOperationException`, стек идентичен 12-01 | `[lc]` |
| 19:42:15.342 | `am_crash: [12201,0,com.microsoft.appmanager,549994052,java.lang.UnsupportedOperationException,...]` | `[lc]` |
| 19:42:15.344 | `Force finishing activity ... CameraStreamActivity` | `[lc]` |
| 19:42:15.410 | `Process com.microsoft.appmanager (pid 12201) has died: fg TOP` | `[lc]` |
| 19:42:15.412 | `Scheduling restart of crashed service ... AgentService in 1000ms for start-requested` | `[lc]` |
| 19:42:15.413 | `Scheduling restart of crashed service ... CameraStreamForegroundService in 10999ms for start-requested` | `[lc]` |
| 19:43:5x | `dumpsys activity services`: `AgentService` снова `isForeground=true foregroundId=101 types=0x10 (connectedDevice)`; `CameraStreamForegroundService` отсутствует | `[lc]` / `reproduction/services.txt` |

Итого от «нажал камеру на ПК» до падения — **84 мс**, от `Connecting to camera service`
до исключения — **25 мс**. Единственное, что успевает сделать приложение, — получить
`CameraManager` и перечислить камеры.

## 5. Что остаётся после падения (почему «служба работает»)
1. `CameraStreamActivity` — в **основном** процессе приложения (`process=` в манифесте не задан) `[apk]`.
2. `CameraStreamForegroundService` (FGS-тип `0x40` = `camera`) — тоже основной процесс `[apk]`.
3. `AgentService` — FGS-тип `0x10` = `connectedDevice`, `START_STICKY`-подобное поведение (`startRequested=true`) `[pkg]`, перезапускается системой через 1 с.
4. `com.microsoft.appmanager:pnsvc` (listener уведомлений) и `:auth` — отдельные процессы, падением не затрагиваются `[pkg]`.

Поэтому на ПК соединение и «камера» остаются в состоянии подключения: живой
`AgentService` держит FGS-уведомление и канал, а UI-процесс падает на каждом новом
открытии экрана камеры — отсюда «постоянные краши после первой попытки».

## 6. Эксперимент: предыдущая версия приложения (12-05, 20:03–20:09)

Владелец установил **1.26101.106.0** (versionCode 8370420) с чистыми данными.

| Время | Событие | Источник |
|---|---|---|
| 20:03:30 | установка, uid `u0_a550` (данные пустые) | `[pkg]` |
| 20:05:02 | старт процесса (`StartUpCoreActivity` — онбординг) | `[lc]` |
| 20:05:21 / 20:05:25 / 20:05:26 / 20:05:41 | `CONNECT/DISCONNECT device 0` дважды (4 с и 15 с) | `[ev]` |
| 20:07:56 | первая запись в логе приложения; сопряжение завершено, разрешения выданы (`CAMERA` в списке) | `[app]` |
| 20:08:36 | ПК: `CameraStreamingChannelRequestHandler: onIncomingChannelRequest ALLOWED`; `CameraStreamService: Camera service initializing` | `[app]` |
| **20:08:43.621** | `FATAL EXCEPTION: main` PID 26104 — тот же `UnsupportedOperationException`, стек тот же, но `pd0.a` вместо `ge0.a` | `[lc]` |
| 20:09:05.627 / 20:09:16.304 | ещё два падения, тот же стек | `[lc]` |

Замечание: две сессии камеры 0 в 20:05 произошли до появления лога приложения
(20:07:56) и до выдачи разрешений — по времени это похоже на сканирование QR при
первичном сопряжении, а не на стриминг. Требует подтверждения владельцем: если в 20:05
на ПК реально шло видео из Phone Link, картина меняется и в 20:08 сработал другой путь.

Байткод `CameraManagerWrapper.getCameraFace` / `getCameraIdsForCameraFace` /
`StreamSessionCameraService.getCameraThatSupportsMode` в 1.26101.106.0 **логически
идентичен** 1.26102.152.0 (`analysis/dex_dump_old.txt`), отличие только в карте R8.
Вывод: падение не является регрессией обновления 2026-11-19.

## 7. Обновление прошивки (12-06)

| Время | Событие | Источник |
|---|---|---|
| — | установлена сборка мейнтейнера **v13.1-20261121** (было `v13.0-BETA-20261002`), build date 2026-11-21, ядро 6.1.174 | `snapshots/after_ota/system_info.txt` |
| — | vendor-раздел прежний (`...:16/BP2A.250605.031.A3/...`) | там же |
| — | камер по-прежнему 8, `6/7 = EXTERNAL`, mapping `0→"0", 1→"1", 2→"5"` | `snapshots/after_ota/SUMMARY.txt` |
| 18:15:20.808 | `FATAL EXCEPTION` PID 6004, тот же `UnsupportedOperationException`, тот же стек | `snapshots/after_ota/crash.txt` |
| 18:15:29.398 | повтор, PID 25673 | там же |
| 18:15:49–18:17:48 | другие приложения (Telegram) спокойно открывают камеру 0 — HAL жив | `[ev]` |

Вывод: обновление ROM не изменило конфигурацию камер; ни версия прошивки, ни версия
приложения на поведение не влияют.
