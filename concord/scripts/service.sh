service_event() {
  [ -d "${L:-}" ] || return 0
  # Only fixed event codes; a full log partition must not block service control.
  printf "%s service-event %s\n" "$(date +%Y-%m-%dT%H:%M:%S)" "$1" 2>/dev/null >>"$L/boot.log" || :
}
alive() {
  [ -s pid ] && read -r pid < pid && [ "$(readlink /proc/$pid/exe)" = "$(readlink -f "$B")" ]
}
ready() {
  diag_ports startup >/dev/null 2>&1 || return 1
  [ "$mode" != tun ] || [ -e /sys/class/net/ccord0 ]
}
finish() {
  if [ -s recovery.pending ] && read -r _id _delay _mode recovery_reason < recovery.pending; then
    recovery_record 已取消
  fi
  rm -f recovery.pending service.id
  dns_drop || echo "DNS 清理失败" >&2
  cleanup
  if alive; then
    kill "$pid" 2>/dev/null
    n=0; while alive && [ "$n" -lt 8 ]; do sleep 1; n=$((n+1)); done
    if alive; then kill -9 "$pid" 2>/dev/null; fi
  fi
  rm -f pid sockets running paused
}

toggle_proxy() {
  alive && read -r mode < running || fail "Offline"
  case "$mode" in
    tun|tproxy|redir) :;;
    *) fail "Mixed 模式没有透明接管";;
  esac
  if [ "$1" = pause ]; then
    if [ -f paused ]; then echo Paused; return 0; fi
    hook_action=-D; hook_undo=-I
    if [ "$mode" = tun ]; then hook_action=del; hook_undo=add; fi
  else
    if [ ! -f paused ]; then echo Resumed; return 0; fi
    [ ! -e "$M/disable" ] && [ ! -e "$M/remove" ] && ready || fail "服务未就绪，保持暂停"
    hook_action=-I; hook_undo=-D
    if [ "$mode" = tun ]; then hook_action=add; hook_undo=del; fi
  fi
  changed_hooks=
  # Do not leave half the UID ranges attached if the caller disconnects.
  trap '' HUP INT TERM
  if switch_hooks && alive; then
    if [ "$1" = pause ]; then
      if dns_drop && true > paused; then service_event paused; echo Paused; return 0; fi
    elif dns_install && rm -f paused; then service_event resumed; echo Resumed; return 0; fi
    finish; fail "DNS 切换失败，已停止服务"
  fi
  if ! restore_hooks || ! alive; then
    finish; fail "接管切换失败，已停止服务"
  fi
  fail "接管切换失败，已恢复原状态"
}

# A WebUI shell inherits Android’s app freezer group. Move only this new
# service child, before it spawns threads. Never move the manager or caller.
service_exec() {
  role=$1; shift
  group=$(sed -n "s/^0:://p" /proc/$$/cgroup)
  case "$group" in
    /apps/*|/uid_*/pid_*)
      if ! echo "$$" > /sys/fs/cgroup/cgroup.procs || ! grep -qx "0::/" /proc/$$/cgroup; then
        echo "$(date) $role: cannot leave manager cgroup; use boot service" >>"$L/boot.log"
        exit 1
      fi;;
  esac
  echo "$(date) $role pid=$$ cgroup=${group:-unknown} -> $(sed -n "s/^0:://p" /proc/$$/cgroup)" >>"$L/boot.log"
  exec "$@"
}
launch() {
  if command -v setsid >/dev/null 2>&1; then
    exec nohup setsid /system/bin/sh "$M/ctl.sh" "$@"
  else
    exec nohup /system/bin/sh "$M/ctl.sh" "$@"
  fi
}
start() {
  select_core "$mode"
  if alive; then echo "Already running ($pid)"; return 0; fi
  [ ! -e "$M/disable" ] && [ ! -e "$M/remove" ] || fail disabled
  if [ "$mode" != mixed ]; then
    for other in sing-box mihomo clash; do
      if pidof "$other" >/dev/null 2>&1; then fail "Stop $other first"; fi
    done
  fi
  dns_drop || fail "DNS 旧规则未清理"
  cleanup
  rm -f paused recovery.pending service.id || fail "Cannot clear pause state"
  if [ "$mode" = tun ] && [ -e /sys/class/net/ccord0 ]; then fail "ccord0 occupied"; fi
  stage_rules "$mode" || fail "Rule data: $mode"
  "$M/internal/bin/subctl" stage-ui "$M/internal/dashboard" "$H/ui-official" || fail ui
  render "$mode" >"$L/check.log" 2>&1 || { service_event failed-check; fail "Check $L/check.log"; }
  export CONCORD_ROOT_TUN=1 HOME="$H" TMPDIR="$D"
  [ ! -f "$L/core.log" ] || mv -f "$L/core.log" "$L/core.previous.log"
  launch core-exec </dev/null >"$L/core.log" 2>&1 &
  pid=$!; echo "$pid" > pid
  n=0
  until alive && ready; do
    if ! kill -0 "$pid" 2>/dev/null || [ "$n" -ge 37 ]; then
      [ "$mode" != tproxy ] || echo "核心异常退出或 1053、7893、双栈 7894 监听未就绪，请检查端口和核心日志" >tproxy.error
      service_event failed-core; finish
      if core_trial && ! kill -0 "$pid" 2>/dev/null; then
        core_commit "$previous" || fail "核心回退失败"
        echo "新核心未就绪，已回退，正在重试"
        start; return $?
      fi
      fail "Startup failed: $L/core.log"
    fi
    if [ "$n" -lt 4 ]; then sleep 0.5 || sleep 1; else sleep 1; fi
    n=$((n+1))
  done
  if ! setup_net || ! alive; then
    service_event failed-route
    finish
    if [ "$mode" = tproxy ] && [ -s tproxy.error ]; then fail "$(head -n 1 tproxy.error)"; fi
    fail "Routing failed; stopped"
  fi
  if ! dns_install; then
    service_event failed-dns
    reason="DNS 接管失败：检查 nat REDIRECT、owner 和 IPv6 REJECT"
    [ "$mode" != tproxy ] || echo "$reason" >tproxy.error
    finish; fail "$reason"
  fi
  # Some Android policies restrict the UUID sysctl. mktemp still gives this
  # launch a unique ticket without depending on that permission.
  if ! echo "$mode" > running || ! CONCORD_WATCH_ID=$(mktemp service.XXXXXX) ||
     ! mv -f "$CONCORD_WATCH_ID" service.id || ! echo "$CONCORD_WATCH_ID" > service.id; then
    finish; fail "Cannot record service generation"
  fi
  export CONCORD_WATCH_ID
  launch watch-exec "$pid" </dev/null >>"$L/boot.log" 2>&1 &
  watcher=$!; sleep 1
  if ! kill -0 "$watcher" 2>/dev/null || ! alive; then service_event failed-watch; finish; fail "Monitor failed: $L/boot.log"; fi
  if core_trial; then core_commit "$core_slot $core_tag${slot_cap:+ $slot_cap}" || echo "核心确认记录写入失败" >&2; fi
  service_event "ready-$mode"
  echo "Running $mode ($pid)"
}

# The exiting watcher owns the delay, never the ctl lock. A token ties both
# sides of the delay to one launch, independent of PID reuse.
recovery_allowed() {
  [ ! -e "$ROOT/recovery-off" ] && [ ! -e paused ] &&
    [ ! -e "$M/disable" ] && [ ! -e "$M/remove" ] && [ ! -e "$M/update" ] &&
    [ ! -e /data/adb/modules_update/concord_root ] && [ ! -e "$ROOT/.reset-request" ]
}
recovery_record() {
  printf "%s %s %s\n" "$(date +%Y-%m-%dT%H:%M:%S)" "$recovery_reason" "$1" > recovery.last.new &&
    mv -f recovery.last.new recovery.last || :
}
recovery_clock() {
  read -r clock _idle < /proc/uptime || return 1
  clock=${clock%%.*}
  read -r boot_id < /proc/sys/kernel/random/boot_id || return 1
}
recovery_window() {
  recovery_clock || return 1
  first=0; second=0
  if [ -s recovery.window ] && read -r window_boot recent older < recovery.window && [ "$window_boot" = "$boot_id" ]; then
    case "$recent:$older" in *[!0-9:]*|:*|*:) return 1;; esac
    if [ "$recent" -gt 0 ] && [ $((clock-recent)) -lt 300 ]; then first=$recent; fi
    if [ "$older" -gt 0 ] && [ $((clock-older)) -lt 300 ]; then second=$older; fi
  fi
  [ "$second" = 0 ]
}
reap_core() {
  [ -s pid ] && [ "$(cat pid)" = "$1" ] || return 0
  [ "$(cat service.id 2>/dev/null)" = "$3" ] || return 0
  retry=no
  case "$2" in
    core-exited) alive && return 0; recovery_reason=核心异常退出;;
    tun-missing) recovery_reason=网卡丢失;;
    disabled) recovery_reason=已禁用;;
    *) return 1;;
  esac
  if [ -n "$3" ] && [ "$2" != disabled ] && [ -s running ] && recovery_allowed; then retry=yes; fi
  echo "$(date) reap pid=$1 reason=$2" >>"$L/boot.log"
  finish
  [ "$retry" = yes ] || return 0
  if ! recovery_window; then recovery_record 已停止重试; return 0; fi
  delay=3; [ "$first" = 0 ] || delay=15
  printf "%s %s %s %s\n" "$3" "$delay" "$mode" "$recovery_reason" > recovery.pending || return 1
  recovery_record 等待恢复
}
recover_core() {
  [ -s recovery.pending ] && read -r pending_id delay prior_mode recovery_reason < recovery.pending &&
    [ -n "$1" ] && [ "$pending_id" = "$1" ] || return 0
  rm -f recovery.pending || return 1
  if ! recovery_allowed || [ -e pid ] || [ -e running ] || [ "$mode" != "$prior_mode" ]; then
    recovery_record 已取消; return 0
  fi
  if ! recovery_window; then recovery_record 已停止重试; return 0; fi
  printf "%s %s %s\n" "$boot_id" "$clock" "$first" > recovery.window.new &&
    mv -f recovery.window.new recovery.window || return 1
  if (trap - EXIT; start); then recovery_record 恢复成功
  else recovery_record 恢复失败; fi
}
wait_recovery() {
  [ -s recovery.pending ] && read -r pending_id delay rest < recovery.pending &&
    [ "$pending_id" = "$1" ] || return 0
  case "$delay" in 3|15) sleep "$delay" || return 1;; *) return 1;; esac
  attempts=0
  while [ -s recovery.pending ]; do
    /system/bin/sh "$M/ctl.sh" recover "$1" && return 0
    attempts=$((attempts+1)); [ "$attempts" -lt 30 ] || return 1
    sleep 1
  done
}

watch_core() {
  watch_id=${CONCORD_WATCH_ID:-}
  reason=core-exited; misses=0
  while alive && [ "$pid" = "$2" ]; do
    sleep 5
    [ ! -e "$M/disable" ] && [ ! -e "$M/remove" ] || { reason=disabled; break; }
    if [ "$mode" = tun ] && [ ! -e /sys/class/net/ccord0 ]; then
      misses=$((misses+1)); [ "$misses" -lt 3 ] || { reason=tun-missing; break; }
    else misses=0; fi
    dns_tick || :
  done
  tries=0
  while [ "$(cat pid 2>/dev/null)" = "$2" ]; do
    if /system/bin/sh "$M/ctl.sh" reap "$2" "$reason" "$watch_id"; then
      wait_recovery "$watch_id"; exit $?
    fi
    tries=$((tries+1)); [ "$tries" -lt 100 ] || fail "reap timeout $2"
    sleep 1
  done
  exit 0
}

restart_service() {
  new=$mode
  if [ "$1" = mode ]; then new=$2; valid "$new"; fi
  (select_core "$new" && render "$new" preflight) >"$L/check.log" 2>&1 || fail "Invalid config; previous service kept"
  prev=$mode; was=0; if alive; then was=1; fi
  finish
  echo "$new" > mode || fail mode
  if (mode=$new; start); then exit 0; fi
  echo "$prev" > mode
  if [ "$was" = 1 ] && [ "$new" != "$prev" ]; then
    (mode=$prev; start) || fail "Recovery failed; see logs"
  fi
  fail "Failed to start $new; restored mode $prev"
}
