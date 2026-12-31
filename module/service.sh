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
  /system/bin/sh "$MOD/ctl.sh" start
) </dev/null >>"$ROOT/logs/boot.log" 2>&1 &
