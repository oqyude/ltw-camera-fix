# LTW Camera Fix (Xposed module)

Xposed-модуль, который убирает падение **Microsoft Link to Windows** (`com.microsoft.appmanager`)
при использовании телефона как камеры на устройствах, где вендорский HAL отдаёт приложениям
камеры с `ANDROID_LENS_FACING = LENS_FACING_EXTERNAL`.


## Модули в этом репозитории

| Модуль | Что делает |
|---|---|
| **LTW Camera Fix** (корень репозитория) | Xposed-модуль: убирает `LENS_FACING_EXTERNAL`-камеры из `getCameraIdList()` для Link to Windows |
| **[adb-lan](adb-lan/README.md)** | KernelSU/Magisk-модуль с кнопкой-переключателем ADB по TCP 5555, доступ только из текущей подсети Wi-Fi |

Обе сборки кладутся в `dist/` одним прогоном CI (`.gitea/workflows/build.yml`, `.github/workflows/build.yml`).

## Проблема

Link to Windows отображает `LENS_FACING` только для двух значений (`FRONT = 0`, `BACK = 1`),
а на остальные бросает `java.lang.UnsupportedOperationException()` без перехвата — процесс падает
на главном потоке ещё **до** открытия камеры:

```
java.lang.UnsupportedOperationException
  at com.microsoft.mmx.agents.camera.CameraManagerWrapper.getCameraFace(:36)
  at com.microsoft.mmx.agents.camera.CameraManagerWrapper.getCameraIdsForCameraFace(:27)
  at com.microsoft.mmx.agents.camera.StreamSessionCameraService.getCameraThatSupportsMode(:3)
  ...
```

Достаточно, чтобы в `CameraManager.getCameraIdList()` попал хотя бы один `EXTERNAL`-идентификатор
(на Xiaomi POCO F6 / crDroid — камеры `6` и `7`), и каждый вызов «Камеры» из Phone Link убивает процесс.

## Что делает модуль

Хукает `android.hardware.camera2.CameraManager#getCameraIdList` **только для пакета
`com.microsoft.appmanager`** и выкидывает из результата камеры с `LENS_FACING == 2`
(`LENS_FACING_EXTERNAL`). APK приложения не изменяется, подпись Microsoft остаётся —
вход в аккаунт и обновления из Play работают как обычно.

Лог: `logcat | grep LTWCameraFix`

```
[LTWCameraFix] hook installed for com.microsoft.appmanager
[LTWCameraFix] dropped EXTERNAL cameras [6, 7] from [0,1,2,3,4,5,6,7]
```

## Требования

* Root с Zygisk: **KernelSU Next / Magisk** + Zygisk-провайдер (например, [NeoZygisk](https://github.com/JingMatrix/NeoZygisk));
* Xposed-фреймворк: [Vector](https://github.com/JingMatrix/Vector) (или LSPosed) — поддерживает
  legacy-модули, поэтому APK собирается без Gradle и без зависимости от их SDK.

Проверено на: POCO F6 (`peridot`), crDroid `v13.1-20261121` (Android 17, SDK 37),
KernelSU Next + NeoZygisk v2.4 + Vector v2.2.

## Полное восстановление с нуля

Пошаговая инструкция «поставить KernelSU-стек и модуль заново» (с командами, диагностикой и откатом): **[docs/RESTORE.md](docs/RESTORE.md)**.

## Установка

### Вариант 1 — готовый zip (KernelSU)

1. Скачать `ltw_camera_fix-<version>.zip` из релизов/артефактов CI.
2. `ksud module install ltw_camera_fix-<version>.zip` (или через менеджер KernelSU/Magisk).
3. Перезагрузка. `service.sh` модуля установит APK и (если установлен Vector) включит модуль
   и пропишет scope `com.microsoft.appmanager`.

### Вариант 2 — только APK

1. `adb install ru.oqyude.ltwcamerafix-<version>.apk` (или установить файлом).
2. В менеджере Vector/LSPosed включить модуль **LTW Camera Fix** и добавить в scope
   `com.microsoft.appmanager`.
3. Перезапустить приложение (force-stop) — хук применяется при старте процесса.

CLI (Vector): `vector-cli modules enable ru.oqyude.ltwcamerafix`,
`vector-cli scope set ru.oqyude.ltwcamerafix com.microsoft.appmanager`.

## Сборка

Нужны JDK 17+, Android SDK (`platforms;android-37.0`, `build-tools;37.0.0`) и `python3`.

```bash
export ANDROID_SDK_ROOT=/path/to/android-sdk
./scripts/build.sh
```

Результат в `dist/`:

* `ru.oqyude.ltwcamerafix-<version>.apk` — подписанный Xposed-модуль;
* `ltw_camera_fix-<version>.zip` — модуль KernelSU/Magisk, который ставит APK на загрузке.

`VERSION` можно задать переменной окружения (`VERSION=1.2.3 ./scripts/build.sh`).

### CI

`.github/workflows/build.yml` и `.gitea/workflows/build.yml` собирают оба артефакта и складывают
их в артефакты сборки. Для Gitea Actions достаточно включить workflows в репозитории.

## Ключ подписи

`keystore/dev.jks` — публичный dev-ключ (пароль `ltwpatch`, alias `ltw`). Подпись Xposed-модуля
ничего не защищает; ключ в репозитории нужен только для того, чтобы сборки были воспроизводимы
и `adb install -r` обновлял модуль, а не требовал переустановки. Замените на свой, если хотите.

## Откат

```bash
vector-cli modules disable ru.oqyude.ltwcamerafix   # выключить хук
ksud module uninstall ltw_camera_fix                # снять KSU-модуль
adb uninstall ru.oqyude.ltwcamerafix                # удалить APK
```

После отката Link to Windows снова начнёт падать при открытии камеры — это ожидаемое поведение
без фикса.

## Ограничения

* Хук работает только для `com.microsoft.appmanager`; другим приложениям, которые спотыкаются
  о `EXTERNAL`-камеры, он не помогает.
* Если Microsoft изменит имя класса/метода (`CameraManagerWrapper.getCameraFace`), хука это
  не касается — перехватывается платформенный `CameraManager.getCameraIdList`, а он стабилен.
* Правильное решение — на стороне приложения (пропускать неизвестное лицо камеры) или ROM
  (не отдавать `EXTERNAL`-камеры приложениям). Модуль — локальный обход.

## Как это выяснилось

Разбор падения, доказательства и отвергнутые варианты (патч APK, откат приложения, обновление
прошивки, frida) — в [`docs/investigation/`](docs/investigation/README.md).

## Лицензия

MIT, см. `LICENSE`.
