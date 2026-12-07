#!/system/bin/sh
# KernelSU/Magisk "Action" button: toggle ADB over TCP for the current Wi-Fi subnet.
MODDIR=${0%/*}
PORT=5555
STATE=/data/adb/adb_lan.state
LOG=/data/adb/adb_lan.log

log() { echo "$(date '+%F %T') $*" >> "$LOG"; }

say() {
    echo "$*"
    log "$*"
    # best-effort notification (root can post)
    cmd notification post -S bigtext -t "ADB over LAN" tag_adb_lan "$*" >/dev/null 2>&1
}

wifi_ip()  { ip -4 addr show wlan0 2>/dev/null | sed -n 's/.*inet \([0-9.]*\)\/.*/\1/p' | head -1; }
wifi_cidr(){ ip -4 route show dev wlan0 2>/dev/null | grep -o '[0-9]\{1,3\}\(\.[0-9]\{1,3\}\)\{3\}/[0-9]\{1,2\}' | head -1; }

drop_rules() {
    net="${1:-}"
    while iptables -D INPUT -p tcp --dport "$PORT" -j DROP 2>/dev/null; do :; done
    if [ -n "$net" ]; then
        while iptables -D INPUT -p tcp --dport "$PORT" -s "$net" -j ACCEPT 2>/dev/null; do :; done
    fi
}

restart_adbd() { stop adbd; sleep 1; start adbd; sleep 1; }

if [ "$(cat "$STATE" 2>/dev/null)" = "on" ]; then
    say "ADB over LAN: OFF"
    NET="$(cat /data/adb/adb_lan.net 2>/dev/null)"
    setprop service.adb.tcp.port ""
    drop_rules "$NET"
    restart_adbd
    echo off > "$STATE"
    rm -f /data/adb/adb_lan.net
    exit 0
fi

IP="$(wifi_ip)"
CIDR="$(wifi_cidr)"
if [ -z "$IP" ]; then
    say "ADB over LAN: no Wi-Fi address, nothing to expose"
    exit 1
fi
[ -n "$CIDR" ] || CIDR="$(echo "$IP" | cut -d. -f1-3).0/24"

setprop service.adb.tcp.port "$PORT"
restart_adbd

# allow only the local subnet, drop the rest (defence in depth; adb still needs an authorised key).
# ORDER MATTERS: -I puts a rule on top, so DROP goes first and the ACCEPT for the subnet ends up above it.
iptables -I INPUT -p tcp --dport "$PORT" -j DROP 2>/dev/null
iptables -I INPUT -p tcp --dport "$PORT" -s "$CIDR" -j ACCEPT 2>/dev/null

echo on > "$STATE"
echo "$CIDR" > /data/adb/adb_lan.net
say "ADB over LAN: ON  ->  adb connect $IP:$PORT   (allowed only from $CIDR)"
