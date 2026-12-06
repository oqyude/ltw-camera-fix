#!/bin/sh
# Runs when the module zip is installed by KernelSU / Magisk.
ui_print "- LTW Camera Fix"
ui_print "- The Xposed module APK is installed on first boot by service.sh"
set_perm "$MODPATH/service.sh" 0 0 0755
