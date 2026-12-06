# Разбор падения: UnsupportedOperationException в CameraManagerWrapper.getCameraFace

## 1. Наблюдаемое исключение

```
12-05 19:42:15.332 12201 12201 E AndroidRuntime: FATAL EXCEPTION: main
12-05 19:42:15.332 12201 12201 E AndroidRuntime: Process: com.microsoft.appmanager, PID: 12201
12-05 19:42:15.332 12201 12201 E AndroidRuntime: java.lang.UnsupportedOperationException
12-05 19:42:15.332 12201 12201 E AndroidRuntime: 	at ge0.a(:3)
12-05 19:42:15.332 12201 12201 E AndroidRuntime: 	at com.microsoft.mmx.agents.camera.CameraManagerWrapper.getCameraFace(:36)
12-05 19:42:15.332 12201 12201 E AndroidRuntime: 	at com.microsoft.mmx.agents.camera.CameraManagerWrapper.getCameraIdsForCameraFace(:27)
12-05 19:42:15.332 12201 12201 E AndroidRuntime: 	at com.microsoft.mmx.agents.camera.StreamSessionCameraService.getCameraThatSupportsMode(:3)
12-05 19:42:15.332 12201 12201 E AndroidRuntime: 	at com.microsoft.mmx.agents.camera.StreamSessionCameraService.openInitialCamera(:13)
12-05 19:42:15.332 12201 12201 E AndroidRuntime: 	at com.microsoft.mmx.agents.camera.StreamSessionCameraService.initializeCameraAsync(:6)
12-05 19:42:15.332 12201 12201 E AndroidRuntime: 	at com.microsoft.mmx.agents.camera.CameraStreamService.initializeCameraAsync(:31)
12-05 19:42:15.332 12201 12201 E AndroidRuntime: 	at com.microsoft.mmx.agents.camera.ui.viewmodels.StreamConnectingViewModel.setupStream(:6)
12-05 19:42:15.332 12201 12201 E AndroidRuntime: 	at com.microsoft.mmx.agents.camera.ui.viewmodels.StreamConnectingViewModel.onStartView(:16)
12-05 19:42:15.332 12201 12201 E AndroidRuntime: 	at com.microsoft.mmx.agents.camera.ui.views.CameraStreamContentKt$lambda$0$0$0(:4)
...
12-05 19:42:15.342 1894 3704 I am_crash: [12201,0,com.microsoft.appmanager,549994052,java.lang.UnsupportedOperationException,NULL,...]
```

Исключение **без сообщения** (`new UnsupportedOperationException()`), создаётся на
главном потоке (Compose-кадр → `onStartView` → `setupStream`).

## 2. Что реально делает код (статический разбор APK)

APK 1.26102.152.0 (base.apk, 96 МБ, 11 dex), `classes3.dex`. Классы обфусцированы,
поэтому имена методов восстановлены по стектрейсу.

### `ge0.a()` — источник исключения (`classes2.dex`)

```
new-instance v0, Ljava/lang/UnsupportedOperationException;
invoke-direct v0, UnsupportedOperationException-><init>()V
throw v0
```

Единственный метод класса — «бросить `UnsupportedOperationException` без текста».
Это и есть строка `:3` в стектрейсе.

### `CameraManagerWrapper.getCameraFace(String) → CameraFace`

Дамп байткода (`analysis/dex_dump_camera.txt`) в псевдокоде:

```kotlin
fun getCameraFace(cameraId: String): CameraFace {
    val c = cameraManager.getCameraCharacteristics(cameraId)   // :"getCameraCharacteristics"
    val facing = c.get(CameraCharacteristics.LENS_FACING)      // Integer!
    return when (facing.toInt()) {
        0 -> CameraFace.FRONT                                  // LENS_FACING_FRONT = 0
        1 -> CameraFace.BACK                                   // LENS_FACING_BACK  = 1
        else -> throw UnsupportedOperationException()           // ← ge0.a()
    }
}
```

Проверка по байткоду: `if-eqz v0, → FRONT`, `const/4 v1,1; if-ne v0,v1, → ge0.a()`,
иначе `BACK`. Никакой третьей ветки у приложения нет.

### `CameraManagerWrapper.getCameraIdsForCameraFace(CameraFace)`

```kotlin
val out = ArrayList<String>()
for (id in cameraManager.cameraIdList) {          // ← перечисление ВСЕХ камер
    if (getCameraFace(id) == face) out.add(id)    // ← здесь падает
}
return out
```

### `getMainCameraId(CameraFace)`

Тот же цикл по `cameraIdList` с тем же `getCameraFace(id)`; если ничего не нашлось —
бросает `CameraStreamException(CameraError.NO_CAMERA_AVAILABLE)`. То есть «мягкий»
выход у приложения **предусмотрен**, но только для случая «камер данного лица нет»,
а не «камера с непонятным facing».

### `CameraFace` (`classes3.dex`)

Enum содержит **ровно два** значения: `FRONT` (`value=0`) и `BACK` (`value=1`).
Значения для `LENS_FACING_EXTERNAL = 2` в модели данных приложения нет.

## 3. Отсюда — цепочка «facing → исключение»

`LENS_FACING` в Android принимает только три значения:
`FRONT = 0`, `BACK = 1`, `EXTERNAL = 2` (`CameraCharacteristics.LENS_FACING_EXTERNAL`).

- `0` → `FRONT`, `1` → `BACK` — штатно;
- `2` (`EXTERNAL`) → приложение уходит в `else` и **бросает `UnsupportedOperationException`**;
- `null` — исключено: перед `intValue()` байткод делает `getClass()` (Kotlin null-check), это дало бы `NullPointerException`.
- Значение `2` — единственная достижимая «неизвестная» ветка.

Значит: **в `CameraManager.getCameraIdList()` на этом устройстве присутствует камера,
у которой `ANDROID_LENS_FACING = EXTERNAL (2)`.**

## 4. Какая это камера (устройство отдаёт 8 камер)

`dumpsys media.camera` → блок `Camera HAL device device@1.1/vendor_qti/N static information`
(полная таблица — `inventory/camera_capabilities.txt`):

| HAL id | `Facing:` (API1) | `android.lens.facing` | capabilities | logical type | physicalIds |
|---|---|---|---|---|---|
| 0 | Back | `BACK` | 13 шт. (BACKWARD_COMPATIBLE, RAW, …) | 0 | — |
| 1 | Front | `FRONT` | 13 шт. | 0 | — |
| 2 | Back | `BACK` | 12 шт. (RAW) | 0 | — |
| 3 | Back | `BACK` | 14 шт. (+LOGICAL_MULTI_CAMERA) | 0 | `[2 0]` |
| 4 | Back | `BACK` | 14 шт. (+LOGICAL_MULTI_CAMERA) | 7 | `[2 0]` |
| 5 | Front | `FRONT` | 13 шт. | 7 | — |
| **6** | Front (API1) | **`EXTERNAL`** | 3 шт. (`PRIVATE_REPROCESSING BURST_CAPTURE YUV_REPROCESSING`) | — | — |
| **7** | Front (API1) | **`EXTERNAL`** | 3 шт. | — | — |

Устройства 6 и 7 — «виртуальные/служебные» камеры Xiaomi (сенсор 12000×9000 = 108 Мп,
`com.xiaomi.sessionparams.clientName`, ресурс-кост 0). Только у них `lens.facing = EXTERNAL`.

Сервис камеры о них знает (в `dumpsys` есть `== Camera device 6/7 dynamic info`), а
разрешение `EXTERNAL` в Android означает «внешняя камера» и **не скрывает** устройство
от `cameraIdList()` (скрываются `hidden`/физические камеры логических устройств).

### Почему это доказательство, а не догадка

1. Исключение возникает только при `facing ∉ {0,1}` (п. 2–3, байткод).
2. На устройстве ровно два устройства с `facing = EXTERNAL` — id 6 и 7.
3. Ни одна из этих камер не является физическим потомком логической (у 3 и 4 `physicalIds = [2 0]`), значит скрытой она не считается.
4. Падение происходит в цикле по `cameraIdList`, а не при `openCamera()` — в `[ev]` нет ни одного `CONNECT` от приложения.

=> приложение перечисляет 6 и/или 7, получает `EXTERNAL` и падает.

**Ограничение доказательства:** прямой дамп `CameraManager.getCameraIdList()` требует
выполнения кода на устройстве (`app_process`/скрипт), что ТЗ запрещает. Поэтому вывод —
логическое исключение (высокая достоверность), а не прямое наблюдение. Проверка одной
командой описана в `hypotheses.md`, п. H1-verify.

## 5. Почему падение происходит до открытия камеры и почему оно повторяется

- `openInitialCamera()` сначала вызывает `getCameraThatSupportsMode()` → `getCameraIdsForCameraFace()`;
  сбой на этапе **построения списка**, до `cameraManager.openCamera(...)`.
- Исключение не перехвачено ни в `openInitialCamera`, ни в `initializeCameraAsync`
  (там `exceptionally(...)` навешивается уже на `CompletableFuture`, до которого
  управление не доходит), поэтому оно убивает главный поток.
- Повторяемость: экран камеры открывается при каждом запросе с ПК; системный
  `AgentService` перезапускается и снова делает приложение «на связи», поэтому
  следующий клик по «Камера» снова доходит до `CameraStreamActivity` и снова падает.

## 6. Ошибки приложения (для отчёта Microsoft/в issue)

1. `getCameraFace()` бросает исключение на любое лицо, кроме `FRONT`/`BACK`, вместо
   того чтобы вернуть «неизвестно»/`null` и пропустить камеру.
2. `getCameraIdsForCameraFace()` не фильтрует `EXTERNAL`-камеры (`LENS_FACING_EXTERNAL`
   легально встречается на устройствах с внешними/виртуальными камерами).
3. Исключение из GUI-пути не поймано — падает весь процесс, включая FGS.
4. `CameraFace`-enum неполон относительно платформенного набора значений.
