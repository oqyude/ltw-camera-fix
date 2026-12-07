# LTW Camera Fix (Xposed module)

Xposed-модуль для Android, который убирает падение **Microsoft Link to Windows**
(`com.microsoft.appmanager`) при использовании телефона как камеры. Проблема возникает на
устройствах, где вендорский HAL отдаёт приложениям камеры с
`ANDROID_LENS_FACING = LENS_FACING_EXTERNAL`.

В этом репозитории — только этот модуль: `module.prop`, скрипты KernelSU, полезная нагрузка
`module/` и сборка, которая кладёт готовый KSU- zip в `dist/`.

## Проблема

Link to Windows умеет отображать только `LENS_FACING_FRONT` и `LENS_FACING_BACK`, а на любое
другое значение бросает `java.lang.UnsupportedOperationException` без перехвата — процесс падает
на главном потоке ещё до открытия камеры:

```
java.lang.UnsupportedOperationException
  at com.microsoft.mmx.agents.camera.CameraManagerWrapper.getCameraFace(:36)
  at com.microsoft.mmx.agents.camera.CameraManagerWrapper.getCameraIdsForCameraFace(:27)
  at com.microsoft.mmx.agents.camera.StreamSessionCameraService.getCameraThatSupportsMode(:3)
  ...
```

Достаточно, чтобы в `CameraManager.getCameraIdList()` попал хотя бы один `EXTERNAL`-идентификатор,
и каждый вызов «Камеры» из Phone Link убивает процесс.

## Что делает модуль

Хукает `android.hardware.camera2.CameraManager#getCameraIdList` **только для пакета
`com.microsoft.appmanager`** и выкидывает из результата камеры с `LENS_FACING == 2`
(`LENS_FACING_EXTERNAL`). APK приложения не изменяется, подпись Microsoft остаётся — вход в
аккаунт и обновления из Play работают как обычно.

Лог (`logcat | grep LTWCameraFix`):

```
[LTWCameraFix] hook installed for com.microsoft.appmanager
[LTWCameraFix] dropped EXTERNAL cameras [6, 7] from [0,1,2,3,4,5,6,7]
```

## Проверено на

POCO F6 (`peridot`), crDroid `v13.1-20261121` (Android 17, SDK 37), KernelSU Next +
NeoZygisk v2.4 + Vector v2.2.

## Требования

* Root с Zygisk: **KernelSU Next / Magisk** + Zygisk-провайдер (например,
  [NeoZygisk](https://github.com/JingMatrix/NeoZygisk));
* Xposed-фреймворк: [Vector](https://github.com/JingMatrix/Vector) или LSPosed — модуль
  legacy-формата, поэтому APK собирается без Gradle и без SDK фреймворка.

## Установка

### Вариант 1 — готовый zip (KernelSU/Magisk)

1. Взять `ltw_camera_fix-<version>.zip` из артефактов CI (`dist/*.zip`).
2. Установить и перезагрузиться:

   ```bash
   adb push ltw_camera_fix-<version>.zip /data/local/tmp/
   adb shell ksud module install /data/local/tmp/ltw_camera_fix-<version>.zip
   adb reboot
   ```

   В менеджере KernelSU/Magisk то же самое делается установкой zip-файла.

3. После загрузки `service.sh` модуля поставит APK и, если установлен Vector, включит модуль и
   пропишет scope `com.microsoft.appmanager`.

### Вариант 2 — только APK

1. `adb install ru.oqyude.ltwcamerafix-<version>.apk` (или установить файлом).
2. В менеджере Vector/LSPosed включить модуль **LTW Camera Fix** и добавить в scope
   `com.microsoft.appmanager`.
3. Перезапустить приложение (force-stop) — хук применяется при старте процесса.

CLI (Vector): `vector-cli modules enable ru.oqyude.ltwcamerafix`,
`vector-cli scope set ru.oqyude.ltwcamerafix com.microsoft.appmanager`.

## Сборка

Нужны JDK 17+, Android SDK (`platforms;android-37.0`, `build-tools;37.0.0`) и `python3`.
SDK ищется в `ANDROID_SDK_ROOT` или `ANDROID_HOME`; без них сборка сразу завершается с
понятной ошибкой.

```bash
export ANDROID_SDK_ROOT=/path/to/android-sdk
bash build.sh
```

Результат в `dist/`:

* `ru.oqyude.ltwcamerafix-<version>.apk` — подписанный Xposed-модуль;
* `ltw_camera_fix-<version>.zip` — модуль KernelSU/Magisk, который ставит APK на загрузке.

`VERSION` можно задать переменной окружения (`VERSION=1.2.3 bash build.sh`); по умолчанию
подставляется текущая дата, `module.prop` в репозитории остаётся с `version=0.0.0`.
`versionCode` в zip — `ГГММДД`.

### CI

`.gitea/workflows/build.yml` собирает модуль на self-hosted runner `native` (toolchain
кэшируется в `/var/tmp`) и прикладывает `dist/*.zip` артефактом.

## Подпись

Ключа подписи в репозитории нет. Для релизной подписи задайте:

```bash
export ANDROID_KEYSTORE=/path/to/release.jks
export ANDROID_KEYSTORE_PASS='<store password>'
# опционально:
export ANDROID_KEYSTORE_ALIAS=ltw              # по умолчанию ltw
export ANDROID_KEYSTORE_KEY_PASS='<key pass>'  # по умолчанию = store password
```

Без `ANDROID_KEYSTORE` сборка подписывает APK одноразовым debug-ключом и печатает
предупреждение в лог. Такой APK нельзя обновить поверх релизной подписи — сначала удалите
предыдущую установку. Debug-подпись годится только для локальной проверки.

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
* Перехватывается платформенный `CameraManager.getCameraIdList`, поэтому переименование классов
  внутри Link to Windows хука не ломает.
* Правильное решение — на стороне приложения (пропускать неизвестное лицо камеры) или ROM
  (не отдавать `EXTERNAL`-камеры приложениям). Модуль — локальный обход.

## Где живёт остальное

Разбор падения, доказательства и отвергнутые варианты (патч APK, откат приложения, обновление
прошивки, frida), а также остальные модули для этого устройства — в
[`oqyude/droidos`](https://github.com/oqyude/droidos), каталог
`devices/peridot/investigation/`.

Модуль ADB-over-LAN переехал в отдельный репозиторий
[`oqyude/droidos-adb-lan`](https://github.com/oqyude/droidos-adb-lan).

## Лицензия

MIT, см. `LICENSE`.
