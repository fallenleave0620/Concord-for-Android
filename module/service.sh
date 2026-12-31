#!/system/bin/sh
umask 077
MOD=${0%/*}
ROOT=/data/adb/concord-root
mkdir -p "$ROOT/logs" || exit 1
(
  until [ "$(getprop sys.boot_completed)" = 1 ]; do sleep 3; done
  sleep 5
  [ ! -e "$MOD/disable" ] && [ ! -e "$MOD/remove" ] || exit 0
  "$MOD/internal/bin/subctl" state-boot "$ROOT" || exit 1
  # Always finish a pending layout reset, even when automatic startup is disabled.
  enabled=$("$MOD/internal/bin/subctl" autostart-get "$ROOT") || exit 1
  case "$enabled" in
    true) /system/bin/sh "$MOD/ctl.sh" start;;
    false) echo "开机自启已关闭，跳过启动";;
    *) exit 1;;
  esac
) </dev/null >>"$ROOT/logs/boot.log" 2>&1 &
