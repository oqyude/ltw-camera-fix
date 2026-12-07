#!/system/bin/sh
ui_print "- ADB over LAN (toggle)"
ui_print "- Press the module Action button in the manager to switch TCP 5555 on/off."
ui_print "- Access is limited to your current Wi-Fi subnet; adb keys still apply."
set_perm "$MODPATH/action.sh" 0 0 0755
set_perm "$MODPATH/uninstall.sh" 0 0 0755
