#!/system/bin/sh
NET="$(cat /data/adb/adb_lan.net 2>/dev/null)"
setprop service.adb.tcp.port ""
while iptables -D INPUT -p tcp --dport 5555 -j DROP 2>/dev/null; do :; done
if [ -n "$NET" ]; then while iptables -D INPUT -p tcp --dport 5555 -s "$NET" -j ACCEPT 2>/dev/null; do :; done; fi
sleep 1
stop adbd; start adbd
rm -f /data/adb/adb_lan.state /data/adb/adb_lan.net
