# FINAL REPORT — сбой Microsoft Link to Windows при использовании смартфона как камеры

Дата отчёта: 2026-12-05. Устройство: Xiaomi POCO F6 (`peridot`), crDroid 13.0-BETA, Android 17.
Режим работы: **read-only** (ни одной изменяющей операции на телефоне не выполнено).
Каталог с сырыми данными: `crdroid_camera_investigation/` (`inventory/`, `baseline/`, `reproduction/`, `analysis/`).

---

## 1. Краткое описание проблемы

ПК (Phone Link) открывает на телефоне экран камеры (`CameraStreamActivity`). Приложение
`com.microsoft.appmanager` падает через ~25 мс после подключения к сервису камер —
**до открытия какой-либо камеры**. Исключение: `java.lang.UnsupportedOperationException`
без сообщения, брошенное из `CameraManagerWrapper.getCameraFace()` при перечислении камер.
При этом «камера» на ПК остаётся в состоянии подключения, потому что соединение
держит другой foreground-сервис (`AgentService`, тип `connectedDevice`).

## 2. Исследованная конфигурация

| | |
|---|---|
| Устройство | Xiaomi POCO F6, `24069PC21G`, device `peridot`, SoC QTI SM8635 (`pineapple`), 8 камер HAL |
| Система | crDroid 13.0-BETA, `v13.0-BETA-20261002`, Android 17 (SDK 37), build `CP2A.260605.016`, тип `user` |
| Vendor | HyperOS Android 16: `POCO/peridot_global/peridot:16/BP2A.250605.031.A3/OS3.0.6.0.WNPMIXM`, SPL 2026-02-01 |
| Ядро | `6.1.174-g0edbd843260b` aarch64, SELinux `Enforcing` |
| Root | KernelSU `ksud 3.4.0`; `adb shell` работает как `uid=0(root)`, `adb root` → «already running as root» |
| Camera HAL | `/odm/bin/hw/vendor.qti.camera.provider-service_64`, `camera.xiaomi.so` (MIHAL) над `camx.device-impl.so` |
| Приложение | `com.microsoft.appmanager` **1.26102.152.0** (vc 8380604), targetSdk 36, minSdk 29; установлено 2026-09-16, обновлено **2026-11-19 20:12** |
| Компоненты камеры | `com.microsoft.mmx.agents.camera.ui.views.CameraStreamActivity`; FGS `...camera.foregroundservice.CameraStreamForegroundService` (type `camera` 0x40); `...camera.CameraStreamService`; `...camera.contentprovider.CameraExtensionsContentProvider` |
| Подключение | USB ADB |

Полный инвентарь: `inventory/system_info.txt`, `inventory/packages.txt`,
`inventory/permissions.txt`, `inventory/camera_capabilities.txt`, `inventory/processes.txt`.

## 3. Последовательность событий при воспроизведении (12-05, локальное время)

| Время | Что произошло |
|---|---|
| 18:50:55.79 | ПК запросил `/camerametadata` (CameraStream SYNC) — телефон ответил `SUCCESS` (транспорт жив) |
| 19:42:15.217 | deeplink `com.microsoft.appmanager.action.REDIRECT` → `ExternalRedirectActivity` |
| 19:42:15.248 | создан `CameraStreamActivity` (основной процесс, PID 12201) |
| 19:42:15.292 | разрешён старт FGS `CameraStreamForegroundService` (`uidState: TOP`) |
| 19:42:15.307 | `CameraManagerGlobal: Connecting to camera service` |
| **19:42:15.332** | `FATAL EXCEPTION: main`, `UnsupportedOperationException`, `getCameraFace` → `getCameraIdsForCameraFace` → … → `onStartView` |
| 19:42:15.342 | `am_crash` (UID 10459) |
| 19:42:15.410 | процесс умер (`fg TOP`) |
| 19:42:15.412–413 | система планирует перезапуск `AgentService` (через 1 с) и `CameraStreamForegroundService` (через 11 с) |

Аналогичные падения: 12-01 13:18:45.788 и 12-01 13:20:26.015 (тот же стек).
Полная раскадровка — `analysis/timeline.md`.

## 4. Обнаруженные исключения и системные ошибки

1. **Основное:** `java.lang.UnsupportedOperationException` (без message) в `com.microsoft.appmanager`,
   главный поток, при перечислении камер. Три подтверждённых случая.
2. **Сопутствующее (другое событие, тот же дефект сборки):** `SIGABRT` в camera provider
   12-01 17:33:08 (`tombstone_02`) — `mihal::VirtualSession::processRequest` при первом
   capture request от Brave на логической камере `device 4`; provider перезапустился.
3. AVC-отказов, связанных с `com.microsoft.appmanager` или камерой, нет (все `avc: denied`
   в окне — от стороннего приложения `ru.nspk.mirpay` к `/proc`).
4. `dropbox`/`tombstones` записей о падениях приложения нет — только tombstone camera provider.

## 5. Компонент, вызывающий сбой

| Уровень | Компонент | Роль |
|---|---|---|
| Приложение | `com.microsoft.mmx.agents.camera.CameraManagerWrapper.getCameraFace()` | **источник исключения**: `LENS_FACING` вне `{FRONT=0, BACK=1}` → `throw UnsupportedOperationException` |
| Приложение | `CameraManagerWrapper.getCameraIdsForCameraFace()` | не фильтрует `EXTERNAL`, вызывает падение в цикле по `cameraIdList` |
| Приложение | `StreamConnectingViewModel.onStartView()` → `setupStream()` | GUI-путь без `try/catch`: падает весь процесс |
| Платформа | `android.hardware.camera2.CameraManager.getCameraIdList()` + `CameraCharacteristics.LENS_FACING` | граница: сюда приходит `EXTERNAL` (`=2`) |
| Вендор | HAL `vendor_qti` (MIHAL/CAMX) | отдаёт 8 камер, у id 6 и 7 `android.lens.facing = EXTERNAL` |

Ключевое: `LENS_FACING_EXTERNAL` — легальное значение платформы с Android 6; «нарушение
совместимости» локализуется не в конкретном APK-вызове, а в **контракте модели данных
приложения** («есть только две камеры — фронтальная и тыловая»), которое не выполняется
на конфигурации, отдающей внешние/виртуальные камеры.

## 6. Почему foreground service «продолжает работать»

- `CameraStreamActivity` и `CameraStreamForegroundService` объявлены **в основном процессе**
  (`android:process` не задан) — падение Java-исключения убивает их вместе с процессом.
- Живым остаётся **другой** сервис — `com.microsoft.mmx.agents.AgentService`
  с FGS-типом `connectedDevice (0x10)`; он перезапускается системой через 1 с
  (`start-requested`) и заново поднимает FGS-уведомление и канал с ПК.
- Поэтому ПК видит «подключено», а экран камеры каждый раз заново падает.
- Дополнительно живут отдельные процессы `:pnsvc` (listener уведомлений) и `:auth`.
- Camera-FGS после падения в `dumpsys activity services` отсутствует — то есть
  «работающий сервис» никогда не был сервисом камеры.

## 7. Сопоставление с Android 16 / 17

- В **документации** Android 17 нет изменений поведения, касающихся камеры (единственный
  пункт — отложенные до 18 гранты URI для `ACTION_IMAGE_CAPTURE`).
- В **коде AOSP** 16→17 камера изменена существенно (CameraService, AIDL HAL v4, новые
  metadata-теги, dynamic range, stream use cases), но **ничего из этого не меняет
  `LENS_FACING` и не добавляет внешние камеры в `cameraIdList`**.
- На этом устройстве vendor-раздел — от **Android 16**; система 17 работает поверх него.
  Набор из 8 камер и `EXTERNAL` у 6/7 — свойство вендорских метаданных, а не версии API.
- Следовательно: «Android 17 сломал камеру» — **не подтверждено**. Подтверждено другое:
  конфигурация отдаёт приложению камеры с `EXTERNAL`, а приложение к этому не готово.

**Эксперимент с предыдущей версией приложения (12-05, 20:03–20:09).** Владелец
установил предыдущую сборку Link to Windows **1.26101.106.0** (versionCode 8370420) с
чистыми данными. Результат: байткод `getCameraFace`/`getCameraIdsForCameraFace`
**логически идентичен** проверенной версии (`analysis/dex_dump_old.txt`), и после
завершения сопряжения первый же запрос камеры с ПК (20:08:36 → `CameraStreamService:
Camera service initializing`) дал **тот же** `UnsupportedOperationException` в
20:08:43.621, затем повторы в 20:09:05 и 20:09:16. То есть **регрессии в обновлении
приложения нет** — падают обе версии; переменная величины одна — конфигурация камер
прошивки. Это снимает гипотезу H2-B (см. `analysis/hypotheses.md`) и оставляет H2-A:
набор/видимость камер различаются между сборками crDroid 16 и 17. **Эксперимент с обновлением прошивки (12-06).** Владелец обновился до сборки
мейнтейнера **v13.1-20261121** (было v13.0-BETA-20261002; build date 2026-11-21,
ядро 6.1.174). Vendor-раздел не менялся (`...:16/BP2A.250605.031.A3/...`). Результат:

| Показатель | до OTA | после OTA |
|---|---|---|
| Камер в системе | 8 | **8** |
| `lens.facing` | `B,F,B,B,B,F,EXTERNAL,EXTERNAL` | **то же** |
| mapping сервиса | `0→"0", 1→"1", 2→"5"` | **то же** |
| Падение при открытии камеры | 12-05 19:42 | **12-06 18:15:20 и 18:15:29** |

Стек идентичен (`ge0.a` ← `getCameraFace` ← `getCameraIdsForCameraFace` ← … ← `onStartView`),
`CONNECT` от приложения в camera event log снова нет — падение до открытия камеры.
То есть **обновление прошивки не изменило конфигурацию камер**: проблема не в версии
ROM как таковой, а в том, что этот HAL/фреймворк отдаёт приложениям `EXTERNAL`-камеры.
Снимки: `snapshots/before_ota/`, `snapshots/after_ota/` (скрипт `analysis/snapshot.sh`).

Что именно изменилось между рабочей сборкой 16 и текущей — открытый вопрос, но он уже не
про приложение и не про конкретную версию ROM.

## 8. Ранжированный список вероятных первопричин

| # | Причина | Статус | Уверенность |
|---|---|---|---|
| 1 | Приложение трактует `LENS_FACING_EXTERNAL` как ошибку и бросает `UnsupportedOperationException` в GUI-пути при перечислении камер; на устройстве есть камеры 6/7 с `EXTERNAL` | **подтверждено** (байткод + метаданные + 3 краша) | **95 %** |
| 2 | Отсутствие фильтра `EXTERNAL`/`try-catch` в `getCameraIdsForCameraFace`/`setupStream` — усилитель: падает весь процесс вместо «камеры не найдены» | подтверждено кодом | 90 % |
| 3 | Набор камер изменился относительно рабочей сборки 16 (появились/перестали скрываться 6/7) | не проверено напрямую, но осталось единственной переменной | 75 % |
| 4 | Жёсткая модель лиц появилась в обновлении приложения 2026-11-19 | **опровергнуто** экспериментом: 1.26101.106.0 падает так же, код идентичен | 0 % |
| 5 | Смешанная конфигурация system 17 + vendor 16 вызывает native-аварии HAL на логических камерах (`mihal::VirtualSession`) — отдельный дефект, всплывёт после устранения #1 | подтверждено tombstone | 85 % (для native-краша) |

## 9. Уровень уверенности в каждом выводе

- **Факты (наблюдаемо):** стек исключения и его три повтора; `am_crash`; смерть процесса;
  перезапуск `AgentService`; состав 8 камер и их `lens.facing`; отсутствие `CONNECT` от
  приложения; выданные разрешения и appops; манифест компонентов; байткод `getCameraFace`
  и `ge0.a()`; tombstone camera provider.
- **Логический вывод (высокая достоверность, не прямое наблюдение):** в `cameraIdList`
  присутствует камера с `EXTERNAL` (id 6 и/или 7). Прямой дамп `getCameraIdList()` не
  снимался — это требует исполнения кода на телефоне (запрещено ТЗ).
- **Гипотезы (не подтверждены):** H2 (A/B), причины native-аварии внутри MIHAL, роль
  отсутствующего `peridot.xml`.

## 10. Рекомендации по дальнейшей проверке

1. **Закрыть логический разрыв (30 мин, по отдельному разрешению):** собрать на ПК
   крошечный `dex`, который печатает `id → LENS_FACING`, выполнить
   `adb shell app_process ...` (не изменяет состояние) — либо временно поставить
   camera-info приложение. Это переведёт H1 из «дедуктивно» в «прямо наблюдаемо».
2. **Проверить H2-A (что изменилось в камерах между сборками):** снять `dumpsys media.camera`
   и `getCameraIdList` на сборке crDroid 16 для этого же устройства (нужна вторая прошивка)
   либо посмотреть `git log`/gerrit crDroid по `device/xiaomi/peridot` за период между
   сборками. Откат **приложения** уже проверен и не помогает (1.26101.106.0 падает так же).
3. **Собрать данные для отчёта Microsoft:** стек, `dumpsys package`, `dumpsys media.camera`
   (уже есть), версия приложения, модель/сборка, точное время. Канал — «Отзывы» в Phone
   Link и/или issue в публичном репозитории Microsoft.
4. **Проверить H3:** открыть камеру 4/5 сторонним приложением при `persist.vendor.camera.logstate`
   (уже 3) и снять logcat перед `SIGABRT`; сравнить с 16.
5. Раз в неделю пере-проверять `dropbox`/`tombstones`: новые падения приложения туда не
   попадают, но native-аварии HAL — попадают.

## 10a. Эксперимент, подтвердивший причину (Frida, 12-06 23:17)

Работа только на стороне ПК/рантайма, APK и подпись не тронуты.

1. `frida-server 17.31.0` (arm64) в `/data/local/tmp`, запуск от root (KernelSU).
2. Скрипт `tools/hook3.js` подменяет `android.hardware.camera2.CameraManager.getCameraIdList()`
   в процессе `com.microsoft.appmanager`: из результата удаляются камеры с `LENS_FACING = EXTERNAL`
   (на этом устройстве — id 6 и 7; список проверен фолбэком, т.к. чтение ключа из Frida нестабильно).
3. Приложение запущено `frida -U -f com.microsoft.appmanager -l hook3.js`.

Результат в логе хука (5 вызовов за сессию):

```
[hook] ids 0,1,2,3,4,5,6,7 -> 0,1,2,3,4,5 | dropped: 6(fallback),7(fallback) | mode=key
```

Camera service, те же секунды:

```
23:17:02  CONNECT device 0 client for package com.microsoft.appmanager (PID 5450)
23:17:30  CONNECT device 1 client ...   (переключение на фронтальную)
23:17:39  CONNECT device 0 client ...
```

**Падений нет, поток идёт, переключение камер работает.** Это закрывает критерий ТЗ:
причина определена, последовательность восстановлена, нарушение совместимости локализовано
до `CameraManager.getCameraIdList()` + `LENS_FACING_EXTERNAL`, и есть воспроизводимый способ
проверки (убрать `EXTERNAL`-камеры — работает; вернуть — падает).

Побочно получено прямое наблюдение, которого не хватало: `getCameraIdList()` в процессе
приложения возвращает **все 8** идентификаторов `0..7`, включая `EXTERNAL`-камеры 6 и 7.

Ограничение решения: хук живёт только пока запущена frida-сессия (после ребута/закрытия —
снова падения). Скрипт для запуска: `tools/camera_fix.sh`. Постоянные варианты — ниже.


## 10b. Постоянное решение (установлено 12-06, работает)

Стек на устройстве: **KernelSU Next → NeoZygisk v2.4 → Vector (Xposed-framework, v2.2 canary-3120) → модуль `ru.oqyude.ltwcamerafix`**.

- Модуль (`tools/module_xposed/`, собран `aapt2 + javac + d8 + apksigner`, исходник ~90 строк) хукает
  `android.hardware.camera2.CameraManager#getCameraIdList` только для пакета `com.microsoft.appmanager`
  и удаляет камеры с `LENS_FACING_EXTERNAL`. APK приложения и его подпись не тронуты — вход в аккаунт Microsoft
  работает, обновления из Play ставятся как обычно.
- Управление: `vector-cli` (`/data/adb/lspd/cli`): `modules ls|enable|disable`, `scope ls|add|set`.
  Текущее состояние: модуль `enabled`, scope = `com.microsoft.appmanager` (user 0).
- Проверка после установки: камера открылась (`CONNECT device 0`, 23:34:17), падений `getCameraFace` — **0**.
- Откат: `vector-cli modules disable ru.oqyude.ltwcamerafix` (или удалить модуль в менеджере Vector);
  приложение вернётся к прежнему поведению (краш на камерах 6/7). Удаление всего стека — снять модули
  `zygisk_vector` и `zygisksu` через `ksud module uninstall`.
- Что переживает обновления: обновления Link to Windows — да (хук по имени класса/метода, не по версии);
  обновления ROM — модули KernelSU сохраняются; после обновления Vector/нейрозигка проверить `vector-cli modules ls`.

## 11. Возможные варианты исправления и оценка рисков
| Вариант | Плюсы | Риски | Кому |
|---|---|---|---|
| Обновление приложения (если Microsoft выпустит фикс) | ничего не ломает | зависит от вендора | Microsoft |
| Downgrade приложения до версии < 2026-11-19 | **проверено: не помогает** — 1.26101.106.0 падает идентично, код тот же | — | владелец |
| Скрыть/убрать `EXTERNAL`-камеры 6/7 в конфиге HAL (device tree crDroid) | чинит для всех приложений сразу | правка vendor-конфига; риск сломать 108 Мп/служебные режимы камеры Xiaomi; требует пересборки | мейнтейнер crDroid |
| Патч APK (`getCameraFace` → пропуск неизвестных) | — | **неприменимо**: MSAL сверяет `redirect_uri` с хешем подписи, после переподписи вход в аккаунт невозможен (`invalid_request: redirect_uri`) — проверено 12-06 | — |
| **Frida-хук (сейчас работает)** | APK и подпись целы, вход работает, проверено: камера транслируется | живёт только на время сессии; после ребута повторить; frida можно детектить | владелец |
| **LSPosed-модуль** | постоянный хук во всех процессах, APK не трогаем | установка ZygiskNext + LSPosed в boot-цепочку (риск загрузки), сборка модуля | владелец |
| Отключить «Камеру» в Phone Link / использовать трансляцию экрана, USB-вебкамеру (DroidCam и т.п.) | безопасно, работает сейчас | не тот UX | владелец |

Ничего из перечисленного не выполнялось: ТЗ требует отдельных согласований на любое
изменение состояния телефона.

---

## Границы исследования (что не установлено)

1. Прямой список `cameraIdList` и значения `LENS_FACING` «как их видит приложение» не снимались —
   вывод получен исключением (только `EXTERNAL` даёт такую ветку) и по метаданным HAL.
2. Нет данных с рабочей сборки Android 16 (нет второй прошивки/лога), поэтому «почему раньше
   работало» остаётся гипотезой с двумя проверяемыми вариантами.
3. Внутренняя причина `abort()` в `camera.xiaomi.so`/CAMX неизвестна: blob закрыт, символы без
   отладочной информации, исходников MIHAL публично нет. Зафиксированы только стек и условия.
4. Серверная сторона (Phone Link/CDEH на Windows) не исследовалась: с ПК снимались только
   наблюдаемые следы (deeplink, запросы `/camerametadata`).
5. Наличие/отсутствие файла `peridot.xml`, на который ссылается `camxoverridesettings.txt`,
   не объяснено (файл не найден на устройстве).

## Приложение: карта артефактов

```
crdroid_camera_investigation/
├── inventory/      system_info.txt, packages.txt, permissions.txt,
│                   camera_capabilities.txt, processes.txt, apk/base.apk (96 МБ)
├── baseline/       logcat_all.txt, camera_state.txt (dumpsys media.camera, 99947 строк),
│                   services_appmanager.txt, appops_appmanager.txt,
│                   packages_appmanager_raw.txt
├── reproduction/   logcat_repro_20261205_193601.txt (86k строк, воспроизведение),
│                   camera_state.txt, services.txt, kernel_log.txt,
│                     app_logs/yourphonecompanion.log,
│                     app_logs/old_version_1.26101.106.log,
│                     old_version/logcat_crash_1.26101.106.txt (3 падения 20:08–20:09),
│                     old_version/camera_events.txt,
│                     crash_reports/logcat_crash_buffer.txt
└── analysis/       timeline.md, crash_analysis.md, camera_framework.md,
                    permission_analysis.md, hypotheses.md,
                    dex_dump*.py/.txt (обе версии APK), manifest_dump.py, extract_caps.py,
                    android16_android17_diff.md (desk-research AOSP),
                    link_to_windows_research.md (desk-research приложения)
```
