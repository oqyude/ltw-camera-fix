# Camera framework на этом устройстве (Android 17 system + Android 16 vendor)

Источник данных: `dumpsys media.camera` (полный дамп — `baseline/camera_state.txt`,
99947 строк), `dumpsys appops`, props `persist.vendor.camera.*`, tombstone_02.

## 1. Что видит сервис камер

```
Number of camera devices: 8
Number of normal camera devices: 3
Number of public camera devices visible to API1: 3
    Device 0 maps to "0"
    Device 1 maps to "1"
    Device 2 maps to "5"
Active Camera Clients: []
```

- Провайдер HAL: AIDL `android.hardware.camera.provider.ICameraProvider/vendor_qti/0`
  (v2.0, remote), 8 устройств `device@1.1/vendor_qti/0..7`.
- «Normal» = 3, «видимых API1» = 3, но устройств 8: 3 и 4 — логические
  (`ANDROID_LOGICAL_MULTI_CAMERA` + `physicalIds=[2 0]`), 6 и 7 — `EXTERNAL`.
- Публичная нумерация **не непрерывна**: одно из публичных устройств отдаётся приложению
  под идентификатором `"5"`, а не `"2"`. Любое приложение, которое строит свою логику на
  предположении «id = 0,1,2…», на этой сборке ошибётся.
- 6 и 7 — `facing = EXTERNAL`, capability-набор урезан до
  `PRIVATE_REPROCESSING BURST_CAPTURE YUV_REPROCESSING`, `resource_cost = 0`,
  сенсор 12000×9000, присутствует вендорский ключ `com.xiaomi.sessionparams.clientName`.
  Это служебные «виртуальные» камеры MIHAL, а не физические модули.

Полная таблица по 8 устройствам (facing, capabilities, logical type, physicalIds,
pixelArraySize, resource cost): `inventory/camera_capabilities.txt`.

## 2. Camera HAL: Xiaomi MIHAL поверх Qualcomm CAMX

| Компонент | Файл |
|---|---|
| HAL-сервис | `/odm/bin/hw/vendor.qti.camera.provider-service_64` |
| Xiaomi-обёртка | `/odm/lib64/hw/camera.xiaomi.so` (классы `mihal::VirtualCamera`, `mihal::VirtualSession`) |
| CAMX | `/odm/lib64/camx.device-impl.so`, `/vendor/lib64/android.hardware.camera.device-V2-ndk.so` |
| Конфиг | `/odm/etc/camera/camxoverridesettings.txt` (`multiCameraLogicalXMLFile=peridot.xml`, `isPhyicalMultiCameraSupported=TRUE`, `multiCameraEnable=TRUE`, `raiserecoverysigabrt=TRUE`) |
| Конфиг MIHAL | `/odm/etc/camera/mihal_overlap/*.json`, `/odm/etc/camera/xiaomi/*.json` |
| Физические модули | `persist.vendor.camera.mi.module.info = back_main=0x80; back_ultra=0x5B; front_main=0x71` |

`multiCameraLogicalXMLFile=peridot.xml` указывает на файл, которого **нет** ни в
`/odm`, ни в `/vendor`, ни в `/system_ext` (`find / -name "peridot*.xml"` → только
кэш приложения камеры). То есть либо конфиг вкомпилирован в blob, либо файл
действительно отсутствует — это открытый вопрос (см. `hypotheses.md`, H3).

## 3. Второй (native) дефект: падение provider на логической камере

`tombstone_02` (12-01 17:33:08.842), процесс `/odm/bin/hw/vendor.qti.camera.provider-service_64`:

```
signal 6 (SIGABRT), code -1 (SI_QUEUE)
#00 abort
#01 mihal::VirtualSession::processRequest(std::shared_ptr<mihal::CaptureRequest>)+2592
#02 mihal::VirtualCamera::processCaptureRequest(std::shared_ptr<mihal::CaptureRequest>)+1044
#03 mihal::(anonymous namespace)::processCaptureRequest_(camera3_device const*, camera3_capture_request*)+128
#04 CameraDeviceSession::processOneCaptureRequest(...)
...
```

Обстоятельства: за 0.3 с до падения `com.brave.browser` (PID 7038) сделал
`CONNECT device 4`; в момент падения в fd погибшего процесса висят
`/dmabuf:ImageReader-640x480f23m2-7038-0` (640×480, YUV_420_888) — то есть HAL
упал на **первом capture request** для логической камеры 4 (`logical_camera_type=7`,
`physicalIds=[2 0]`).

Характерно: `Process uptime: 0s` — сервис был только что запущен, а `raiserecoverysigabrt=TRUE`
в `camxoverridesettings.txt` означает, что CAMX по своей политике превращает внутреннюю
ошибку в `SIGABRT` вместо мягкого `ERROR_CAMERA_DEVICE`.

Это отдельный от Link to Windows дефект той же сборки (любое приложение, открывающее
камеру 4 с 640×480 YUV-стримом, рискует уронить camera provider). Для Link to Windows он
важен как **следующее препятствие**: после устранения Java-краша приложение вполне может
выбрать одну из виртуальных камер (5/6/7) и попасть уже в HAL.

## 4. Что изменилось между Android 16 и 17 (по коду AOSP, без догадок)

Подробный диф — `analysis/android16_android17_diff.md`. Кратко и только то, что
касается нашего случая:

- **В документации Android 17 нет ни одного изменения поведения, касающегося камеры**
  (`behavior-changes-all` / `behavior-changes-17`, проверено): единственный пункт —
  ограничение неявных URI-грантов для `ACTION_IMAGE_CAPTURE`, и он отложен до Android 18.
- В коде CameraService между `android16-release` и `android17-release` изменения есть
  (114 файлов), но они про потоки/динамический диапазон/AIDL v4 — **не про
  `LENS_FACING` и не про состав `cameraIdList`**.
- Значение `LENS_FACING_EXTERNAL = 2` существует с Android 6 и не менялось.
- Следовательно, сам по себе переход 16→17 **не объясняет** появление `EXTERNAL`-камер
  в списке: список формируется из вендорских метаданных (`vendor_qti` provider) и правил
  скрытия в CameraService, а вендор здесь — от Android 16.

Иными словами: причина не в «сломанном API 37», а в **наборе камер, которые эта
конфигурация (crDroid 17 + vendor 16 HyperOS) отдаёт приложениям**, плюс в **жёсткой
модели лиц камеры внутри приложения**. Почему на crDroid 16 не падало — открытый
вопрос с проверяемыми вариантами (см. `hypotheses.md`, H2).

## 5. Синхронные наблюдения

- Пока приложение падало, никакая камера не была занята: `Active Camera Clients: []`.
  То есть это **не** конфликт за камеру и не `ERROR_CAMERA_IN_USE`.
- `dumpsys media.camera` не показал ни одного `CONNECT`/`DISCONNECT` от
  `com.microsoft.appmanager` за всё время после boot 11-27 — приложение ни разу не
  доходило до открытия устройства.
