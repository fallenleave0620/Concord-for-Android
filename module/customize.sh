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
# The manager still writes module.prop and update after customize.sh returns.
live=/data/adb/modules/concord_root
schedule_hot() {
  [ "$MODPATH" = /data/adb/modules_update/concord_root ] && [ -f "$live/ctl.sh" ] || return 1
  command -v nohup >/dev/null 2>&1 || return 1
  token=$(mktemp "$MODPATH/.hot.XXXXXX") || return 1
  cp "$live/module.prop" "$token" || return 1
  set -- /system/bin/sh -c '. "$1/internal/scripts/upgrade.sh" && wait_hot "$@"' concord-hot "$MODPATH" "$live" "$$" "$token"
  if command -v setsid >/dev/null 2>&1; then set -- setsid "$@"; fi
  nohup "$@" </dev/null >>"$D/logs/upgrade.log" 2>&1 &
}
if [ ! -e "$D/.reset-request" ] && [ "${BOOTMODE:-false}" = true ] && schedule_hot; then
  ui_print "- 已安排后台热更新，请稍候再打开 WebUI。确认升级成功后无需重启。"
  ui_print "- 若未生效，请查看升级日志并重启设备。"
else
  ui_print "- 请重启设备应用暂存版本。"
fi
