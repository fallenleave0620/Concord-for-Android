#!/system/bin/sh
[ "$ARCH" = arm64 ] || abort "Android arm64 required"
[ "$API" -ge 24 ] || abort "Android API 24+ required"
D=/data/adb/concord-root
ui_print "- Concord Root: disable NetProxy / other VPNs first"
umask 077
# Some managers extract the full archive, including distribution-only notices.
case "$MODPATH" in /*/concord_root|/*/module) rm -rf "$MODPATH/META-INF" || abort "Cannot exclude metadata";; esac
mkdir -p "$D/runtime" || abort "Cannot create data directory"
chmod 700 "$D" "$D/runtime"
set_perm_recursive "$MODPATH" 0 0 0755 0644
set_perm "$MODPATH/internal/bin/concord" 0 0 0755
set_perm "$MODPATH/internal/bin/subctl" 0 0 0755
for s in "$MODPATH"/*.sh; do set_perm "$s" 0 0 0755; done
if [ ! -f "$D/config.yaml" ]; then
  if [ -e "$D/mode" ] || [ -e "$D/profile.yaml" ]; then
    : > "$D/.migrate" || abort "Migration marker failed"
    ui_print "- Legacy data: reboot once to migrate into config.yaml; settings retained."
  else
    cp "$MODPATH/internal/default-profile.yaml" "$D/profile.yaml" || abort "Profile error"
    "$MODPATH/internal/bin/subctl" state-init "$D" || abort "Invalid defaults"
    "$MODPATH/internal/bin/subctl" state-export "$D" "$D/runtime" || abort "Snapshot failed"
    rm -f "$D/profile.yaml"
  fi
else
  "$MODPATH/internal/bin/subctl" state-init "$D" || abort "Invalid configuration; old data preserved"
fi
ui_print "- Profile: $D/config.yaml (unified settings)"
# Only touch a previous live module when the manager installs into a separate staging tree.
if [ ! -e "$D/.migrate" ] && { [ "${BOOTMODE:-false}" = true ] || [ "$(getprop sys.boot_completed 2>/dev/null)" = 1 ]; } &&
   [ -x /data/adb/modules/concord_root/ctl.sh ]; then
  if /system/bin/sh "$MODPATH/ctl.sh" hot-upgrade >>"$D/runtime/upgrade.log" 2>&1; then
    ui_print "- Updated live. Reopen WebUI; no device reboot needed for this session."
  else
    ui_print "- Hot upgrade unavailable. Check $D/runtime/upgrade.log and check.log; reboot for staged version."
  fi
else
  ui_print "- First install or offline installation: reboot to activate."
fi
