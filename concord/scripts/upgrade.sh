# Same-ID, userspace-only upgrade. Leave promotion and flags to the root manager.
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
  oldcode=$(sed -n "s/^versionCode=//p" "$live/module.prop")
  newcode=$(sed -n "s/^versionCode=//p" "$M/module.prop")
  case "$oldcode:$newcode" in :*|*:|*[!0-9:]*|*:*:*) fail "Invalid version";; esac
  [ "$oldcode" -ge 1000 ] && [ "$newcode" -ge "$oldcode" ] || fail "Incompatible version"
  if [ ! -s mode ]; then "$M/internal/bin/subctl" state-export "$ROOT" "$R" || fail snapshot; fi
  read -r mode < mode || fail snapshot
  hotfiles="internal webroot README.md action.sh service.sh uninstall.sh ctl.sh module.prop"
  for item in $hotfiles; do
    [ -e "$live/$item" ] && [ ! -L "$live/$item" ] &&
      [ -e "$M/$item" ] && [ ! -L "$M/$item" ] || fail "Incompatible layout: $item"
  done
  for item in internal/bin/concord internal/bin/subctl ctl.sh; do [ -x "$M/$item" ] || fail "$item not executable"; done
  [ -s "$M/webroot/index.html" ] && [ -s "$M/internal/dashboard/index.html" ] || fail "Missing UI"
  (M=$live; load_scripts) || fail "Incomplete live scripts"
  stage=$M; M=$live; B=$M/internal/bin/concord; was_online=0
  [ ! -L "$live/.concord-hot" ] || fail "Unsafe live directory"
  if alive; then was_online=1
  elif [ -e running ] || [ -e pid ]; then
    stale=$(cat pid 2>/dev/null)
    case $stale in ""|*[!0-9]*) fail "Ambiguous service state";; esac
    if [ -d "/proc/$stale" ] || [ -e "/sys/class/net/$T" ] || pidof concord >/dev/null 2>&1; then fail "Ambiguous service state"; fi
    echo "$(date) cleaning stale pid=$stale before upgrade" >>"$L/boot.log"
    finish
  fi
  # Copy first: ENOSPC or a bad profile must not interrupt a working service.
  tmp=$live/.concord-hot
  mkdir "$tmp" || fail "Live directory unavailable or earlier recovery pending"
  resume_old=0; starting=0
  trap hot_rollback EXIT
  mkdir "$tmp/next" "$tmp/old" || exit 1
  for item in $hotfiles; do cp -Rp "$stage/$item" "$tmp/next/" || exit 1; done
  # Exercise the copied scripts and data without overwriting the running cache.
  (
    trap - EXIT
    M=$tmp/next; B=$M/internal/bin/concord; H=$tmp/cache
    load_scripts && mkdir "$H" && stage_rules "$mode" && render "$mode" hot
  ) >"$L/check.log" 2>&1 || fail "New build failed preflight"
  if [ "$was_online" = 1 ]; then
    resume_old=1; finish
    kill -0 "$pid" 2>/dev/null && fail "Core still stopping"
  fi
  for item in $hotfiles; do
    mv "$live/$item" "$tmp/old/" && mv "$tmp/next/$item" "$live/" || exit 1
  done
  if [ "$was_online" = 1 ]; then
    starting=1
    (trap - EXIT; start) && alive || fail "New core failed to start"
  fi
  trap 'unlock "$operation"' EXIT
  rm -rf "$tmp"
  echo "Hot upgrade OK (previous running state preserved)"
}
hot_rollback() {
  trap - EXIT
  trap "" HUP INT TERM
  if [ "$starting" = 1 ]; then finish; fi
  bad=0
  for item in $hotfiles; do
    if [ -e "$tmp/old/$item" ]; then
      if [ -e "$live/$item" ]; then mv "$live/$item" "$tmp/next/" || { bad=1; continue; }; fi
      mv "$tmp/old/$item" "$live/" || bad=1
    fi
  done
  if [ "$bad" = 0 ]; then
    rm -rf "$tmp"
    # The parent still has the staged functions in memory. Recover with the old ones.
    if [ "${resume_old:-0}" = 1 ]; then (load_scripts && start) || echo "Recovery failed, see logs"; fi
  else echo "Recovery incomplete; reboot required"; fi
  unlock failed
  exit 1
}
