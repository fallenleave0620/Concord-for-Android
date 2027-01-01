#!/system/bin/sh
[ "$ARCH" = arm64 ] || abort "Android arm64 required"
[ "$API" -ge 24 ] || abort "Android API 24+ required"
D=/data/adb/concord-root
ui_print "- Concord for Android: disable NetProxy / other VPNs first"
umask 077
# Some managers extract the full archive, including distribution-only notices.
case "$MODPATH" in /*/concord_root|/*/module) rm -rf "$MODPATH/META-INF" || abort "Cannot exclude metadata";; esac
mkdir -p "$D/logs" || abort "Cannot create data directory"
chmod 700 "$D" "$D/logs"
set_perm_recursive "$MODPATH" 0 0 0755 0644
set_perm "$MODPATH/internal/bin/concord" 0 0 0755
set_perm "$MODPATH/internal/bin/subctl" 0 0 0755
for s in "$MODPATH"/*.sh; do set_perm "$s" 0 0 0755; done
helper=$MODPATH/internal/bin/subctl
"$helper" state-install "$D" || abort "Invalid configuration or generation; data preserved"
if [ -e "$D/.reset-request" ]; then
  ui_print "- 大版本升级：重启后隔离旧配置并恢复默认值。请重新添加订阅。"
  ui_print "- Private archive: $D/backups/reset-*/previous/"
fi
ui_print "- Settings: $D/settings.yaml; local Clash profile: $D/config.yaml"
# ctl.sh runs via sh. An old 0644 entry point is not a first installation.
# hot_upgrade itself checks the isolated manager staging path and both IDs.
if [ ! -e "$D/.reset-request" ] && { [ "${BOOTMODE:-false}" = true ] || [ "$(getprop sys.boot_completed 2>/dev/null)" = 1 ]; } &&
   [ -f /data/adb/modules/concord_root/ctl.sh ]; then
  if /system/bin/sh "$MODPATH/ctl.sh" hot-upgrade >>"$D/logs/upgrade.log" 2>&1; then
    ui_print "- Updated live. 已热升级，请重新打开 WebUI；管理器可能仍显示待重启，本次无需重启。"
  else
    ui_print "- Hot upgrade unavailable. Check $D/logs/upgrade.log and check.log; reboot for staged version."
  fi
else
  ui_print "- First install or offline installation: reboot to activate."
fi
