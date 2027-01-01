#!/system/bin/sh
umask 077
M=$(cd "${0%/*}" && pwd) || exit 1
D=/data/adb/concord-root
[ ! -e "$D/.reset-request" ] || { echo "请重启手机完成配置重置" >&2; exit 1; }
B=$M/internal/bin/concord
ROOT=$D
R=$ROOT/runtime
H=$ROOT/cache
L=$ROOT/logs
case "${1:-}" in
  smoke-check|dns-mode|recovery-get) [ -d "$R" ] || exit 1;;
  *) mkdir -p "$R" "$H" "$L" "$ROOT/rules" || exit 1;;
esac
D=$R
cd "$D" || exit 1
fail() { echo "Concord: $*" >&2; exit 1; }

. "$M/internal/scripts/dns.sh" || fail "Missing DNS helper"
load_scripts() {
  . "$M/internal/scripts/apps.sh" || return 1
  . "$M/internal/scripts/network.sh" || return 1
  . "$M/internal/scripts/rules.sh" || return 1
  . "$M/internal/scripts/config.sh" || return 1
  . "$M/internal/scripts/service.sh" || return 1
  . "$M/internal/scripts/upgrade.sh" || return 1
  . "$M/internal/scripts/diagnostics.sh" || return 1
}
load_scripts || fail "Incomplete control scripts"
. "$M/internal/scripts/core.sh" || fail "Missing core helper"
active_mode=
if [ -s mode ]; then read -r active_mode < mode || active_mode=; fi
select_core "$active_mode"

# Diagnostics must work even when migration or snapshot export failed.
case "${1:-}" in
  recovery-get)
    if [ -e "$ROOT/recovery-off" ]; then echo false; else echo true; fi
    if [ -f recovery.last ] && [ ! -L recovery.last ]; then head -n 1 recovery.last; fi
    exit 0;;
  smoke-check) mode=$active_mode; smoke_check; exit $?;;
  dns-mode)
    diag_alive && [ -s running ] && [ ! -d lock ] || exit 1
    before=$pid
    answer=$("$M/internal/bin/subctl" dns-mode) || exit 1
    diag_alive && [ "$before" = "$pid" ] && [ ! -d lock ] || exit 1
    echo "$answer"; exit 0;;
  core-status) core_status;;
  core-check) core_check;;
  pressure) . "$M/internal/scripts/pressure.sh" || exit 1; pressure; exit $?;;
  net-info) net_info; exit $?;;
  autostart-get) exec "$M/internal/bin/subctl" autostart-get "$ROOT";;
  network-summary) exec "$M/internal/bin/subctl" network-summary "$ROOT";;
  dns-share-get) exec "$M/internal/bin/subctl" dns-share-get "$ROOT";;
  ipv6-get) exec "$M/internal/bin/subctl" ipv6-get "$ROOT";;
  tune-get) exec "$M/internal/bin/subctl" tune-get "$ROOT";;
  metrics) metrics; exit $?;;
  diagnose) mode=unknown; if [ -s mode ]; then read -r mode < mode || mode=unknown; fi; diagnose; exit $?;;
  log) [ "$#" = 2 ] || exit 1; safe_log "$2"; exit $?;;
  backups) exec "$M/internal/bin/subctl" backups "$ROOT";;
esac

# Do not export new-format state into a legacy installation before the version gate.
if [ "$1" != hot-upgrade ] && [ "$1" != runtime-config ]; then
  if [ ! -s mode ]; then "$M/internal/bin/subctl" state-export "$ROOT" "$R" || exit 1; fi
  read -r mode < mode || exit 1
  select_core "$mode"
fi

case "$1" in
  key) cat secret; exit $?;;
  sub-list) exec "$M/internal/bin/subctl" list;;
  sub-dns) exec "$M/internal/bin/subctl" dns "$2";;
  cn-info)
    [ "$mode" = tproxy ] && cn_read || fail mode
    echo "$cnflags"
    for fam in 4 6; do kawk 'END {print NR}' "$cndir/ipv$fam-cn-ip" || fail list; done
    cat "$cndir/stamp" || fail stamp; exit 0;;
  app-icons)
    [ "$mode" != mixed ] || fail mixed
    shift
    [ "$#" -ge 1 ] && [ "$#" -le 24 ] || fail count
    for pkg in "$@"; do
      case "$pkg" in ""|*[!A-Za-z0-9_.]*) fail package;; esac
    done
    export CLASSPATH="$M/internal/bin/app-labels.dex"
    exec /system/bin/app_process /system/bin AppLabels "$@";;
  app-labels)
    [ "$mode" != mixed ] || fail mixed
    export CLASSPATH="$M/internal/bin/app-labels.dex"
    exec /system/bin/app_process /system/bin AppLabels;;
  list-apps) [ "$mode" != mixed ] || fail mixed; policy && echo -- && app_catalog || fail "无法读取应用列表"; exit 0;;
  core-exec) service_exec core "$B" run -d "$H" -c "$D/candidate.yaml";;
  watch-exec) service_exec watch /system/bin/sh "$M/ctl.sh" watch "$2";;
  watch) watch_core "$@";;
  status)
    if alive && [ -s running ]; then
      suffix=; [ ! -f paused ] || suffix=" · Paused"
      echo "Online · $(cat running) · PID $pid$suffix"
    else echo "Offline · $mode"; fi; exit 0;;
  panel)
    alive || fail "Offline: see $L/boot.log and $L/core.log"
    am start -a android.intent.action.VIEW -d http://127.0.0.1:9090/ui/ >/dev/null
    echo "127.0.0.1:9090/ui/ · secret: $ROOT/settings.yaml (controller.secret)"; exit $?;;
esac
if ! mkdir lock 2>/dev/null; then
  owner=$(cat lock/pid 2>/dev/null)
  if [ -n "$owner" ] && ! kill -0 "$owner" 2>/dev/null; then
    rm -f lock/pid; rmdir lock && mkdir lock || fail busy
  else fail busy; fi
fi
echo $$ > lock/pid
unlock() {
  result=$?
  [ "${1:-}" != failed ] || result=1
  if [ "$result" = 0 ]; then
    case "${1:-}" in mode|apps|sub-save|sub-update|sub-update-all|sub-select|sub-delete|cn-update|cn-set)
      "$M/internal/bin/subctl" state-save "$ROOT" "$R" || { echo "YAML save failed" >&2; result=1; };;
    esac
  fi
  if [ "${1:-}" != runtime-config ]; then rm -f sub.body sub.check.yaml subs.next subs.pending subs.old; fi
  rm -f lock/pid; rmdir lock
  trap - EXIT
  exit "$result"
}
operation=$1
trap 'unlock "$operation"' EXIT
trap 'exit 1' HUP INT TERM
# Settings changes may restart the core and silently re-enable interception.
if [ -f paused ] && alive; then
  case "$1" in
    restart|mode|apps|sub-save|sub-update|sub-update-all|sub-select|sub-delete|cn-update|cn-set|hot-upgrade)
      fail "已暂停接管，请先恢复或停止服务";;
  esac
fi
case "$1" in core-install|start|restart|mode|apps|sub-save|sub-update|sub-update-all|sub-select|sub-delete|cn-update|cn-set)
  "$M/internal/bin/subctl" state-export "$ROOT" "$R" || exit 1
  read -r mode < mode || exit 1
  select_core "$mode";;
esac
case "$1" in
  runtime-config)
    [ "$#" -eq 1 ] || fail "不支持额外参数"
    if ! alive || ! read -r active < running; then echo offline; exit 0; fi
    valid "$active"
    core_pid=$pid; state=online; [ ! -f paused ] || state=paused
    policy_name=unknown; scope=none
    if [ "$active" != mixed ] && [ -s apps.active ]; then read -r policy_name < apps.active; fi
    case "$policy_name" in all|deny|allow) :;; *) policy_name=unknown;; esac
    if [ -s dns.ipt ]; then read -r scope < dns.ipt; fi
    case "$scope" in apps|shared|none) :;; *) scope=unknown;; esac
    view=$("$M/internal/bin/subctl" runtime-config) || fail "运行配置不可用"
    alive && [ "$core_pid" = "$pid" ] || fail "核心状态已变化，请重试"
    printf "%s %s %s %s %s\n%s\n" "$state" "$active" "$pid" "$policy_name" "$scope" "$view";;
  autostart-set)
    [ "$#" -eq 2 ] || fail "需要 true 或 false"
    "$M/internal/bin/subctl" autostart-set "$ROOT" "$2" || fail "无法保存开机自启设置";;
  core-install|core-reset) core_change "$@";;
  hot-upgrade) hot_upgrade "${2:-}";;
  sub-update-all) sub_change update-all "";;
  sub-save|sub-update|sub-select|sub-delete) sub_change "${1#sub-}" "$2";;
  cn-update|cn-set) cn_change "$@";;
  apps) apps_change "$@";;
  start) start;;
  pause|resume) toggle_proxy "$1";;
  stop) finish; service_event stopped; echo Stopped;;
  recovery-set)
    [ "$#" = 2 ] || fail "需要 true 或 false"
    case "$2" in
      true) rm -f "$ROOT/recovery-off" || fail "无法开启异常恢复";;
      false) touch "$ROOT/recovery-off" || fail "无法关闭异常恢复"
        if [ -s recovery.pending ] && read -r _id _delay _mode recovery_reason < recovery.pending; then
          recovery_record 已取消
        fi
        rm -f recovery.pending || fail "取消恢复失败";;
      *) fail "选项无效";;
    esac;;
  dns-refresh)
    [ "$#" = 2 ] && alive && [ "$pid" = "$2" ] && [ ! -e paused ] &&
      [ ! -e "$M/disable" ] && [ ! -e "$M/remove" ] && [ ! -e "$M/update" ] &&
      read -r active < running && [ "$mode" = "$active" ] || exit 0
    case "$active" in tun|tproxy) dns_refresh || exit 1;; esac;;
  reap) reap_core "$2" "$3" "${4:-}";;
  recover) recover_core "$2";;
  dns-share-set)
    [ "$#" -eq 2 ] || fail "缺少 DNS 共享选项"
    case "$2" in true|false) :;; *) fail "选项无效";; esac
    if alive || [ -e running ] || [ -e paused ]; then fail "请先停止核心"; fi
    "$M/internal/bin/subctl" dns-share-set "$ROOT" "$2" || fail "无法保存系统 DNS 设置"
    "$M/internal/bin/subctl" state-export "$ROOT" "$R" || fail "请检查配置并重启服务";;
  ipv6-set)
    [ "$#" -eq 2 ] || fail "缺少 IPv6 参数"
    case "$2" in true|false) :;; *) fail "IPv6 参数无效";; esac
    if alive || [ -e running ] || [ -e paused ]; then fail "请先停止核心，再修改 IPv6"; fi
    "$M/internal/bin/subctl" ipv6-set "$ROOT" "$2" || fail "配置无效，IPv6 未保存"
    "$M/internal/bin/subctl" state-export "$ROOT" "$R" || fail "已保存，请检查配置并重启服务";;
  tune-set)
    [ "$#" -eq 2 ] || fail "缺少调优配置"
    if alive || [ -e running ] || [ -e paused ]; then fail "请先停止核心，再保存调优参数"; fi
    "$M/internal/bin/subctl" tune-set "$ROOT" "$2" || fail "调优参数无效，未保存"
    "$M/internal/bin/subctl" state-export "$ROOT" "$R" || fail "参数已保存，快照刷新失败，请检查配置";;
  backup) "$M/internal/bin/subctl" backup "$ROOT";;
  restore)
    if alive || [ -e running ] || [ -e paused ]; then fail "请先停止核心，再恢复配置"; fi
    "$M/internal/bin/subctl" restore "$ROOT" "$2" || fail "恢复失败，请检查备份与当前配置"
    "$M/internal/bin/subctl" state-export "$ROOT" "$R" || fail "恢复后快照刷新失败，请重新检查配置";;
  check)
    (
      D=$(mktemp -d "$R/check.XXXXXX") || exit 1
      trap 'rm -f "$D"/mode "$D"/secret "$D"/apps "$D"/cn.state "$D"/subs.json "$D"/profile.yaml "$D"/tuning.json "$D"/shared-dns "$D"/ipv6 "$D"/.state-revision "$D"/sub.body "$D"/sub.check.yaml; rmdir "$D"' EXIT
      cd "$D" && "$M/internal/bin/subctl" state-export "$ROOT" "$D" &&
        read -r mode < mode && select_core "$mode" && render "$mode" check
    ) >"$L/check.log" 2>&1 || fail "配置校验失败，请查看校验日志";;
  restart|mode) restart_service "$@";;
  *) fail "start | stop | restart | pause | resume | status | check | panel | mode tun|tproxy|redir|mixed";;
esac
