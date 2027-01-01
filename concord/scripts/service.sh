service_event() {
  [ -d "${L:-}" ] || return 0
  # Only fixed event codes; a full log partition must not block service control.
  printf "%s service-event %s\n" "$(date +%Y-%m-%dT%H:%M:%S)" "$1" 2>/dev/null >>"$L/boot.log" || :
}
alive() {
  [ -s pid ] && read -r pid < pid && [ "$(readlink /proc/$pid/exe)" = "$(readlink -f "$B")" ]
}
listening() {
  hex=$(printf "%04X" "$1")
  for sock in /proc/"$pid"/fd/*; do readlink "$sock"; done |
    sed -n "s/^socket:\[\([0-9]*\)\]$/\1/p" > sockets
  proto=${2:-tcp}; state=0A; [ "$proto" != udp ] || state=07
  set -- sockets /proc/net/"$proto"
  [ ! -r "/proc/net/${proto}6" ] || set -- "$@" "/proc/net/${proto}6"
  kawk -v state="$state" -v p=":$hex" 'NR==FNR { a[$1]=1; next } $4==state && $2 ~ (p "$") && ($10 in a) {ok=1} END {exit !ok}' "$@"
}
ready() {
  listening 9090 && listening 7890 || return 1
  case $mode in
    tun) listening 1053 && listening 1053 udp && [ -e /sys/class/net/ccord0 ];;
    tproxy) listening 1053 && listening 1053 udp && listening 7893 && listening 7893 udp || return 1
      if ipv6_enabled; then listening 7894 && listening 7894 udp; fi;;
    redir) listening 7892;;
    mixed) return 0;;
  esac
}
finish() {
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
  rm -f paused || fail "Cannot clear pause state"
  if [ "$mode" = tun ] && [ -e /sys/class/net/ccord0 ]; then fail "ccord0 occupied"; fi
  stage_rules "$mode" || fail "Rule data: $mode"
  mkdir -p "$H/ui-official" || fail ui
  cp -R "$M/internal/dashboard/." "$H/ui-official/" || fail ui
  render "$mode" >"$L/check.log" 2>&1 || { service_event failed-check; fail "Check $L/check.log"; }
  export CONCORD_ROOT_TUN=1 HOME="$H" TMPDIR="$D"
  [ ! -f "$L/core.log" ] || mv -f "$L/core.log" "$L/core.previous.log"
  launch core-exec </dev/null >"$L/core.log" 2>&1 &
  pid=$!; echo "$pid" > pid
  n=0
  until alive && ready; do
    if ! kill -0 "$pid" 2>/dev/null || [ "$n" -ge 35 ]; then
      [ "$mode" != tproxy ] || echo "核心异常退出或 1053、7893、双栈 7894 监听未就绪，请检查端口和核心日志" >tproxy.error
      service_event failed-core; finish
      if core_trial && ! kill -0 "$pid" 2>/dev/null; then
        core_commit "$previous" || fail "核心回退失败"
        echo "新核心未就绪，已回退，正在重试"
        start; return $?
      fi
      fail "Startup failed: $L/core.log"
    fi
    sleep 1; n=$((n+1))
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
  echo "$mode" > running
  launch watch-exec "$pid" </dev/null >>"$L/boot.log" 2>&1 &
  watcher=$!; sleep 1
  if ! kill -0 "$watcher" 2>/dev/null || ! alive; then service_event failed-watch; finish; fail "Monitor failed: $L/boot.log"; fi
  if core_trial; then core_commit "$core_slot $core_tag${slot_cap:+ $slot_cap}" || echo "核心确认记录写入失败" >&2; fi
  service_event "ready-$mode"
  echo "Running $mode ($pid)"
}

watch_core() {
  reason=core-exited; misses=0
  while alive && [ "$pid" = "$2" ]; do
    sleep 5
    [ ! -e "$M/disable" ] && [ ! -e "$M/remove" ] || { reason=disabled; break; }
    if [ "$mode" = tun ] && [ ! -e /sys/class/net/ccord0 ]; then
      misses=$((misses+1)); [ "$misses" -lt 3 ] || { reason=tun-missing; break; }
    else misses=0; fi
  done
  tries=0
  while [ "$(cat pid 2>/dev/null)" = "$2" ]; do
    /system/bin/sh "$M/ctl.sh" reap "$2" "$reason" && exit 0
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
