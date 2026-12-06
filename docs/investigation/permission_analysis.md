# Разрешения, AppOps и жизненный цикл foreground service

## 1. Разрешения приложения (com.microsoft.appmanager 1.26102.152.0, targetSdk 36)

Из `dumpsys package` (`inventory/packages_appmanager_raw.txt`) и манифеста APK:

| Разрешение | Запрошено | Выдано |
|---|---|---|
| `android.permission.CAMERA` | да | **granted=true** (USER_SET) |
| `android.permission.FOREGROUND_SERVICE` | да (базовое) | granted |
| `android.permission.FOREGROUND_SERVICE_CAMERA` | да | **granted=true** |
| `android.permission.POST_NOTIFICATIONS` | да | granted |
| `android.permission.RECORD_AUDIO` | да | granted |
| прочее (READ_SMS, READ_CALL_LOG, MANAGE_EXTERNAL_STORAGE, …) | да | выдано/не относится |

## 2. AppOps (Uid u0a459, state=fgsvc)

```
CAMERA:          mode=foreground     ← разрешено «пока используется»
RECORD_AUDIO:    mode=foreground
START_FOREGROUND: allow
MANAGE_EXTERNAL_STORAGE: allow
```

`mode=foreground` для `CAMERA` — это штатное современное состояние: доступ разрешён,
пока приложение в foreground/имеет foreground-сервис соответствующего типа. Если бы
проблема была в while-in-use, мы увидели бы `SecurityException` / `AppOps`-отказ и
сообщение `camera while-in-use` в logcat — ничего этого нет, `CameraManagerGlobal`
спокойно подключается к сервису камер.

## 3. Компоненты камеры (манифест, APK)

| Компонент | Тип | process | foregroundServiceType |
|---|---|---|---|
| `com.microsoft.mmx.agents.camera.ui.views.CameraStreamActivity` | Activity | основной | — |
| `com.microsoft.mmx.agents.camera.foregroundservice.CameraStreamForegroundService` | Service | основной | **`0x40` = camera** |
| `com.microsoft.mmx.agents.camera.CameraStreamService` | Service | основной | — (обычный) |
| `com.microsoft.mmx.agents.camera.contentprovider.CameraExtensionsContentProvider` | Provider | основной | — |
| `com.microsoft.mmx.agents.AgentService` | Service | основной | `0x10` = **connectedDevice** |
| `androidx.room.MultiInstanceInvalidationService` | Service | основной | — |
| `com.microsoft.mmx.agents.PhoneNotificationsListenerService` | Service | `:pnsvc` | — |

Манифест объявляет `usesOptionalLibraries: androidx.camera.extensions.impl` —
приложение умеет OEM-camera-extensions (CameraX Extensions), но само перечисление
камер в проблемном пути идёт через `android.hardware.camera2.CameraManager`
(класс `CameraManagerWrapper`), не через CameraX.

## 4. Что происходит с FGS при падении

1. `CameraStreamActivity` и `CameraStreamForegroundService` живут **в основном процессе**
   приложения (в манифесте `android:process` не задан) → падение Java-исключения
   убивает и UI, и camera-FGS.
2. `am_crash` → `Force finishing activity` → `Process ... has died: fg TOP`.
3. Система планирует перезапуск **двух** сервисов:
   - `AgentService` (FGS `connectedDevice`, `startRequested=true`) — через **1 с**;
   - `CameraStreamForegroundService` — через **11 с**;
4. Фактически после падения в `dumpsys activity services` виден живой `AgentService`
   (`isForeground=true foregroundId=101 types=0x10`) с FGS-уведомлением, а
   `CameraStreamForegroundService` отсутствует.

Отсюда наблюдаемый эффект «foreground service продолжает работать»: это **не тот**
сервис, который обслуживает камеру. Живой `connectedDevice`-FGS держит соединение с ПК
и уведомление, а «камера» на ПК остаётся в состоянии «подключение», потому что
camera-FGS умирает и не переживает перезапуск (следующая попытка снова открывает
`CameraStreamActivity` и снова падает).

## 5. Вывод по разделу 3.4 ТЗ

| Гипотеза | Вердикт |
|---|---|
| Не выдано `CAMERA` | **опровергнуто** (granted, appops=foreground) |
| Не выдано `FOREGROUND_SERVICE_CAMERA` | **опровергнуто** (granted) |
| Запрет while-in-use при старте FGS из фона | **опровергнуто**: старт из `uidState: TOP`, `Background started FGS: Allowed` |
| FGS переживает падение «сам» | **опровергнуто**: переживает другой сервис (`AgentService`, connectedDevice), camera-FGS умирает с процессом |
| Падение в permission-слое | **опровергнуто**: исключение прикладное (`UnsupportedOperationException`), не `SecurityException` |
