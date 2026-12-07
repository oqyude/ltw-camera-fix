# ADB over LAN (toggle)

KernelSU/Magisk-модуль с кнопкой-переключателем: поднимает ADB по TCP на порту 5555
и ограничивает доступ текущей подсетью Wi-Fi. Нужен, чтобы подключаться к телефону
без кабеля (`adb connect <ip>:5555`) — уровень доступа тот же, что по USB: `adb shell`
сразу `uid=0(root)` (KernelSU), работают `install`, `logcat`, `dumpsys`, `push/pull`.

## Установка

```bash
adb push adb-lan-toggle-<version>.zip /data/local/tmp/
adb shell ksud module install /data/local/tmp/adb-lan-toggle-<version>.zip
adb reboot        # KernelSU применяет модуль из modules_update только после загрузки
```

или в менеджере: Модули → «Установить из файла» → ребут.

## Использование

| Действие | Что делать |
|---|---|
| Включить | KernelSU Manager → Модули → **ADB over LAN (toggle)** → кнопка **Action** |
| Выключить | то же нажатие |
| Без GUI | `su -c sh /data/adb/modules/adb_lan_toggle/action.sh` |
| Подключиться с ПК | `adb connect <ip-телефона>:5555` (адрес ищется и через `adb mdns services`) |

После перезагрузки модуль **выключен** — так задумано: порт не открывается сам по себе.

При включении печатается/показывается `adb connect <ip>:5555` и пишется лог в
`/data/adb/adb_lan.log`. Состояние хранится в `/data/adb/adb_lan.state`,
подсеть — в `/data/adb/adb_lan.net`.

## Что именно делает переключатель

Включение:

```sh
setprop service.adb.tcp.port 5555
stop adbd; start adbd
iptables -I INPUT -p tcp --dport 5555 -j DROP
iptables -I INPUT -p tcp --dport 5555 -s "$(текущая подсеть Wi-Fi)" -j ACCEPT
```

Порядок правил важен: `-I` вставляет в начало, поэтому `DROP` ставится первым, а `ACCEPT`
для подсети оказывается выше него. Выключение снимает оба правила, очищает
`service.adb.tcp.port` и перезапускает `adbd`.

## Безопасность

* Порт открыт только для подсети текущего Wi-Fi (`192.168.1.0/24` и подобные), остальным — `DROP`.
* Сверх этого работает обычная авторизация ADB: подключается только хост, чей ключ есть в
  `/data/misc/adb/adb_keys`. Чужой человек в той же сети без ключа не зайдёт.
* В чужом Wi-Fi переключатель лучше держать выключенным: после ребута он и так выключен.
* Извне — только через tailscale (`adb connect <tailscale-ip>:5555`), без проброса портов наружу.

## Разработка

```bash
./adb-lan/build.sh            # соберёт dist/adb-lan-toggle-<version>.zip
```

Скрипт отказывается упаковывать файлы с CRLF: `sh` на телефоне на них падает
(`syntax error: unmatched 'if'`), а правка на Windows легко добавляет `\r\n`.

Проверить на устройстве:

```bash
adb shell 'sh -n /data/adb/modules/adb_lan_toggle/action.sh && echo ok'
adb shell 'iptables -S INPUT | grep 5555'      # ACCEPT для подсети должен быть ВЫШЕ DROP
```
