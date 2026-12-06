# Восстановление фикса с нуля (KernelSU Next → Zygisk → Vector → модуль)

Инструкция для случая «телефон перепрошит / модули слетели / нужно повторить с нуля».
Все команды выполняются с ПК через ADB; на телефоне нужен **root (KernelSU Next)** и включённая
отладка. Ничего в APK Link to Windows не меняется.

## 0. Проверить исходное состояние

```bash
adb shell id                       # ожидаем uid=0(root), context=u:r:ksu:s0
adb shell ksud --version           # KernelSU Next
adb shell ksud module list         # что уже стоит
adb shell pm path com.microsoft.appmanager   # Link to Windows установлен
```

Убедиться, что проблема воспроизводится: Phone Link → «Камера» → приложение падает
(`adb logcat -b crash -d | grep -A3 getCameraFace`). Если не падает — фикс не нужен.

## 1. Zygisk-провайдер (NeoZygisk)

```bash
curl -LO https://github.com/JingMatrix/NeoZygisk/releases/download/v2.4/NeoZygisk-v2.4-289-release.zip
adb push NeoZygisk-v2.4-289-release.zip /data/local/tmp/neozygisk.zip
adb shell ksud module install /data/local/tmp/neozygisk.zip
adb reboot
```

После загрузки:

```bash
adb shell ls /data/adb/modules        # zygisksu
```

**Если `Error: Metamodule installation blocked`** — KernelSU Next разрешает только один метамодуль,
и там уже стоит `hybrid_mount` (KSU создаёт его сам):

```bash
adb shell ksud module uninstall hybrid_mount
adb reboot
adb shell ksud module install /data/local/tmp/neozygisk.zip
```

Альтернатива вместо NeoZygisk — [Zygisk Next](https://github.com/Dr-TSNG/ZygiskNext) (тот же id `zygisksu`,
ставить только один из двух).

## 2. Xposed-фреймворк (Vector)

```bash
curl -LO https://github.com/JingMatrix/Vector/releases/download/canary-3120/Vector-v2.2-3120-Release.zip
adb push Vector-v2.2-3120-Release.zip /data/local/tmp/vector.zip
adb shell ksud module install /data/local/tmp/vector.zip
adb reboot
```

Проверка после загрузки:

```bash
adb shell ls /data/adb/lspd                 # cli, config, log
adb shell /data/adb/lspd/cli status
adb shell /data/adb/lspd/cli modules ls
```

Менеджер (нужен для UI, для CLI не обязателен):

```bash
adb exec-out cat /data/adb/modules/zygisk_vector/manager.apk > manager.apk
adb install -r manager.apk                  # org.matrix.vector.manager
```

## 3. Установка модуля

### Вариант A — APK (быстро, без ребута)

```bash
adb install -r dist/ru.oqyude.ltwcamerafix-<version>.apk
adb shell /data/adb/lspd/cli modules enable ru.oqyude.ltwcamerafix
adb shell /data/adb/lspd/cli scope set ru.oqyude.ltwcamerafix com.microsoft.appmanager
adb shell /data/adb/lspd/cli scope add ru.oqyude.ltwcamerafix com.microsoft.appmanager/0
adb shell am force-stop com.microsoft.appmanager
```

### Вариант B — zip для KernelSU (одним действием)

```bash
adb push dist/ltw_camera_fix-<version>.zip /data/local/tmp/
adb shell ksud module install /data/local/tmp/ltw_camera_fix-<version>.zip
adb reboot
```

`service.sh` этого модуля после загрузки сам поставит APK и (если Vector уже установлен)
включит модуль и пропишет scope.

## 4. Проверка, что фикс работает

```bash
adb shell am force-stop com.microsoft.appmanager
# на ПК: Phone Link → Камера, подержать 20 секунд
adb logcat -d | grep LTWCameraFix
```

Ожидаемо:

```
[LTWCameraFix] hook installed for com.microsoft.appmanager
[LTWCameraFix] dropped EXTERNAL cameras [6, 7] from [0,1,2,3,4,5,6,7]
```

и в сервисе камер:

```bash
adb shell dumpsys media.camera | grep appmanager   # CONNECT device 0
```

Падений в `adb logcat -b crash -d | grep getCameraFace` быть не должно.

## 5. Диагностика

| Симптом | Что проверить |
|---|---|
| нет строки `hook installed` | `vector-cli modules ls` (enabled?), `vector-cli scope ls <pkg>`, приложение перезапущено после включения |
| `hook installed` есть, но камера падает | в логе не было `dropped EXTERNAL` → изменить логику под новую конфигурацию камер (см. п. 6) |
| Vector не грузится (`/data/adb/lspd` пусто) | `ksud module list`, логи `logcat -s Vector*`, был ли ребут после установки |
| `Metamodule installation blocked` | см. п. 1 (снять `hybrid_mount`, ребут) |
| после обновления ROM пропало | повторить п. 2 (модули KSU обычно сохраняются, но проверить `ksud module list`) |

## 6. Если набор камер изменился

Модуль не зашивает id: он читает `ANDROID_LENS_FACING` у каждой камеры и отбрасывает
`LENS_FACING_EXTERNAL` (=2). Проверить текущую картину:

```bash
adb shell dumpsys media.camera | grep -E "Number of camera devices|android.lens.facing" 
```

Если `EXTERNAL`-камер больше нет — модуль можно отключить. Если появились новые — он их тоже
отбросит автоматически.

## 7. Откат

```bash
adb shell /data/adb/lspd/cli modules disable ru.oqyude.ltwcamerafix
adb uninstall ru.oqyude.ltwcamerafix
adb shell ksud module uninstall ltw_camera_fix
# полный откат стека:
adb shell ksud module uninstall zygisk_vector
adb shell ksud module uninstall zygisksu
adb reboot
```

После отката Link to Windows снова падает при открытии камеры — это исходное поведение.

## 8. Проверенные версии (2026-12-06)

| Компонент | Версия |
|---|---|
| Устройство | Xiaomi POCO F6 (`peridot`, `24069PC21G`) |
| Система | crDroid `v13.1-20261121`, Android 17 (SDK 37), vendor HyperOS 16 |
| Root | KernelSU Next, `ksud 3.4.0`, `adb shell` = root |
| Zygisk | NeoZygisk `v2.4 (289)` |
| Xposed | Vector `v2.2 (3120)` |
| Модуль | `ru.oqyude.ltwcamerafix` (этот репозиторий) |
| Link to Windows | `1.26102.152.0` (versionCode 8380604) |

## 9. Что НЕ работает (не повторять)

* **Патч APK Link to Windows** — бесполезен: MSAL сверяет `redirect_uri` с хешем подписи APK,
  после переподписи вход в аккаунт невозможен (`invalid_request: redirect_uri`).
* **Frida-хук** — работает, но живёт только на время сессии; годится лишь для проверки гипотезы.
* **LSPosed 1.9.2 / LSPosed-Irena 2.0** — заявляют поддержку «до Android 16»; на Android 17
  использовать Vector (это тот же LSPosed, поддерживаемый форк того же автора).
