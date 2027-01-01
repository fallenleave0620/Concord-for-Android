# Worker runs before ctl takes the operation lock. Never wait while holding it.
wait_hot() {
  echo "$(date) Hot upgrade waiting"
  case $(sed -n "s/^0:://p" /proc/$$/cgroup) in
    /apps/*|/uid_*/pid_*)
      echo "$$" > /sys/fs/cgroup/cgroup.procs && grep -qx "0::/" /proc/$$/cgroup || { echo "Hot upgrade deferred: cgroup"; return 1; };;
  esac
  elapsed=0
  while [ -d "/proc/$3" ] || [ ! -f "$2/update" ]; do
    [ "$elapsed" -lt 60 ] || { echo "Hot upgrade deferred: timeout"; return 1; }
    sleep 1; elapsed=$((elapsed+1))
  done
  sleep 3
  if [ -f "$4" ] && [ -f "$2/update" ] && /system/bin/sh "$1/ctl.sh" hot-upgrade "$4"; then return 0; fi
  echo "Hot upgrade deferred: check staged installation"; return 1
}

hot_current() {
  [ -f "$live/update" ] && [ ! -L "$live/update" ] && [ ! -e "$stage/update" ] &&
    [ ! -e "$ROOT/.reset-request" ] && [ -f "$ticket" ] && [ ! -L "$ticket" ] &&
    [ "$(stat -c %d:%i "$stage")" = "$stage_id" ] && [ "$(stat -c %d:%i "$live")" = "$live_id" ] || return 1
  for dir in "$stage" "$live"; do
    [ ! -e "$dir/disable" ] && [ ! -e "$dir/remove" ] || return 1
  done
}
# Both builds must use v1 settings, runtime snapshots and split control scripts.
hot_upgrade() {
  live=/data/adb/modules/concord_root
  live_id=$(stat -c %d:%i "$live") && stage_id=$(stat -c %d:%i "$M") || fail "Unknown install layout"
  [ "$M" = /data/adb/modules_update/concord_root ] &&
    [ "$(readlink -f "$live")" = "$live" ] &&
    [ "$(readlink -f "$M")" = "$M" ] &&
    [ "$stage_id" != "$live_id" ] || fail "Not an isolated update"
  for dir in "$M" "$live"; do
    [ -f "$dir/skip_mount" ] && [ ! -e "$dir/remove" ] && [ ! -e "$dir/disable" ] &&
      grep -qx id=concord_root "$dir/module.prop" || fail "Not an active userspace module"
  done
  stage=$M; ticket=$1
  case "$ticket" in "$stage"/.hot.??????) :;; *) fail "Missing upgrade ticket";; esac
  [ "${stage_id%%:*}" = "${live_id%%:*}" ] && hot_current || fail "Manager state changed"
  grep -qx id=concord_root "$ticket" || fail "Bad original metadata"
  oldcode=$(sed -n "s/^versionCode=//p" "$ticket")
  newcode=$(sed -n "s/^versionCode=//p" "$M/module.prop")
  case "$oldcode:$newcode" in :*|*:|*[!0-9:]*|*:*:*) fail "Invalid version";; esac
  [ "$oldcode" -ge 1000 ] && [ "$newcode" -ge "$oldcode" ] || fail "Incompatible version"
  if [ ! -s mode ]; then "$M/internal/bin/subctl" state-export "$ROOT" "$R" || fail snapshot; fi
  read -r mode < mode || fail snapshot
  select_core "$mode" || fail "Core selection failed"
  # README.md is distribution metadata; installers may remove it after customize.sh.
  hotfiles="internal webroot action.sh service.sh uninstall.sh ctl.sh module.prop"
  if [ -f "$live/README.md" ] && [ -f "$M/README.md" ]; then hotfiles="$hotfiles README.md"; fi
  for item in $hotfiles; do
    [ -e "$live/$item" ] && [ ! -L "$live/$item" ] &&
      [ -e "$M/$item" ] && [ ! -L "$M/$item" ] || fail "Incompatible layout: $item"
  done
  for item in internal/bin/concord internal/bin/subctl ctl.sh; do [ -x "$M/$item" ] || fail "$item not executable"; done
  [ -s "$M/webroot/index.html" ] && [ -s "$M/internal/dashboard/index.html" ] || fail "Missing UI"
  (M=$live; load_scripts) || fail "Incomplete live scripts"
  M=$live; was_online=0
  select_core "$mode" || fail "Core selection failed"
  [ ! -e "$live/.concord-hot" ] || fail "Earlier recovery pending"
  # ctl.sh initially checked the staged executable, not the running live one.
  if alive; then
    [ ! -f paused ] || fail "已暂停接管，请先恢复或停止服务"
    was_online=1
  elif [ -e running ] || [ -e pid ]; then
    stale=$(cat pid 2>/dev/null)
    case $stale in ""|*[!0-9]*) fail "Ambiguous service state";; esac
    if [ -d "/proc/$stale" ] || [ -e "/sys/class/net/$T" ] || pidof concord >/dev/null 2>&1; then fail "Ambiguous service state"; fi
    echo "$(date) cleaning stale pid=$stale before upgrade" >>"$L/boot.log"
    finish
  fi
  tmp=$(mktemp -d "${live%/*}/.concord-hot.XXXXXX") || fail "Cannot prepare backup"
  resume_old=0; starting=0
  trap hot_rollback EXIT
  echo "$(date) Hot upgrade preflight"
  (
    trap - EXIT
    M=$stage; H=$tmp/cache
    select_core "$mode" || exit 1
    load_scripts && mkdir "$H" && stage_rules "$mode" && render "$mode" hot
  ) >"$L/check.log" 2>&1 || fail "New build failed preflight"
  hot_current || fail "Manager state changed"
  if [ "$was_online" = 1 ]; then
    resume_old=1; finish
    # A terminated Android process can remain a zombie until its parent reaps it.
    # Verify executable identity rather than treating kill -0 as proof of liveness.
    tries=0
    stopped_exe=$(readlink -f "$B") || fail "Unknown core path"
    while [ "$(readlink "/proc/$pid/exe" 2>/dev/null)" = "$stopped_exe" ]; do
      [ "$tries" -lt 3 ] || fail "Core still stopping"
      sleep 1; tries=$((tries+1))
    done
  fi
  hot_current || fail "Manager state changed"
  echo "$(date) Hot upgrade switching"
  mv "$live" "$tmp/old" || fail "Cannot back up live module"
  mv "$stage" "$live" || fail "Cannot promote staged module"
  # The old update marker stays with the backup until startup succeeds.
  rm -f "$live/${ticket##*/}" || fail "Cannot clear ticket"
  if [ "$was_online" = 1 ]; then
    starting=1
    (trap - EXIT; start) && select_core "$mode" && alive || fail "New core failed to start"
  fi
  trap 'unlock "$operation"' EXIT
  rm -rf "$tmp"
  echo "Hot upgrade OK (previous running state preserved)"
}
hot_rollback() {
  trap - EXIT
  trap "" HUP INT TERM
  if [ "$starting" = 1 ]; then select_core "$mode"; finish; fi
  bad=0
  if [ -d "$tmp/old" ]; then
    if [ -e "$live" ]; then
      [ "$(stat -c %d:%i "$live")" = "$stage_id" ] && [ ! -e "$stage" ] && mv "$live" "$stage" || bad=1
    fi
    [ ! -e "$live" ] && mv "$tmp/old" "$live" || bad=1
  fi
  if [ "$bad" = 0 ]; then
    rm -rf "$tmp"
    # The parent still has the staged functions in memory. Recover with the old ones.
    if [ "${resume_old:-0}" = 1 ]; then (load_scripts && { [ ! -f "$M/internal/scripts/core.sh" ] || . "$M/internal/scripts/core.sh"; } && start) || echo "Recovery failed, see logs"; fi
  else echo "Recovery incomplete; inspect $tmp/old before reboot"; fi
  unlock failed
  exit 1
}
