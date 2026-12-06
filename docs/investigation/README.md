# Исследование: почему Link to Windows падал на камере

Материалы исходного расследования (read-only, 12-05…12-06 2026). Сам фикс — в корне репозитория;
эта папка объясняет, **почему** он такой и что уже проверено/опровергнуто.

## Итог в одном абзаце

`com.microsoft.appmanager` отображает `ANDROID_LENS_FACING` только в `FRONT(0)`/`BACK(1)`,
а на `LENS_FACING_EXTERNAL(2)` бросает `UnsupportedOperationException` **без перехвата**
в GUI-пути (`StreamConnectingViewModel.setupStream`). На crDroid/peridot вендорский HAL отдаёт
приложениям 8 камер, из них id 6 и 7 — `EXTERNAL`. Падение происходит на перечислении камер,
до `openCamera()`. Frida-хук, убирающий эти две камеры из `getCameraIdList()`, полностью
устраняет падение и камера работает — это и есть проверенная причина.

## Документы

| Файл | Что внутри |
|---|---|
| [`FINAL_REPORT.md`](FINAL_REPORT.md) | итоговый отчёт по ТЗ: конфигурация, события, компонент, причины, варианты |
| [`timeline.md`](timeline.md) | раскадровка по времени: 12-01 (первые краши), 12-05 (воспроизведение), 12-06 (OTA, Frida, Vector) |
| [`crash_analysis.md`](crash_analysis.md) | разбор стека и байткода: почему именно `EXTERNAL` даёт исключение |
| [`camera_framework.md`](camera_framework.md) | 8 камер HAL, маппинг id, MIHAL/CAMX, отдельный native-краш `mihal::VirtualSession` |
| [`permission_analysis.md`](permission_analysis.md) | разрешения/AppOps/FGS: почему это не permission-проблема |
| [`hypotheses.md`](hypotheses.md) | гипотезы, что подтвердилось, что опровергнуто (откат приложения, OTA, permissions…) |
| [`android16_android17_diff.md`](android16_android17_diff.md) | desk-research: диф AOSP 16→17 по камере (вывод: API-совместимость тут не при чём) |
| [`link_to_windows_research.md`](link_to_windows_research.md) | desk-research по Link to Windows (частично устарел, есть пометка-коррекция) |
| [`TASK.md`](TASK.md) | исходное ТЗ |

## Доказательства (`evidence/`)

| Файл | Источник |
|---|---|
| [`crash_stack.txt`](evidence/crash_stack.txt) | logcat воспроизведения 12-05 19:42:15: контекст + полный стек |
| [`camera_service_view.txt`](evidence/camera_service_view.txt) | начало `dumpsys media.camera` (8 устройств, маппинг id, журнал событий) |
| [`camera_capabilities.txt`](evidence/camera_capabilities.txt) | по каждому HAL-id: `lens.facing`, capabilities, logical type, physicalIds |
| [`system_info.txt`](evidence/system_info.txt) | build fingerprint, версия crDroid, ядро, SoC |
| [`tombstone_02_head.txt`](evidence/tombstone_02_head.txt) | заголовок native-краша camera provider (отдельный дефект HAL) |

## Инструменты (`tools/`)

| Файл | Назначение |
|---|---|
| [`hook3.js`](tools/hook3.js) | Frida-хук, которым причина была подтверждена (фильтр `EXTERNAL`) |
| [`camera_fix.sh`](tools/camera_fix.sh) | запуск frida-хука «на один раз», без постоянной установки |
| [`patch_dex.py`](tools/patch_dex.py) | патч DEX в APK — **не сработал** из-за MSAL: `redirect_uri` привязан к хешу подписи |

## Что уже проверено и не работает

1. **Патч APK** — после переподписи вход в аккаунт Microsoft невозможен (`invalid_request: redirect_uri`).
2. **Откат Link to Windows** на 1.26101.106.0 — падает идентично, байткод тот же.
3. **Обновление прошивки** до `v13.1-20261121` — набор камер не изменился (8 устройств, 6/7 `EXTERNAL`).
4. **Frida** — работает, но только на время сессии (использовалась как доказательство).

## Что работает

Xposed-модуль `ru.oqyude.ltwcamerafix` (см. корневой `README.md`): фильтрует `EXTERNAL`
в `CameraManager.getCameraIdList()` только для `com.microsoft.appmanager`. APK и подпись
приложения не меняются. Инструкция по восстановлению всей цепочки — [`../RESTORE.md`](../RESTORE.md).
