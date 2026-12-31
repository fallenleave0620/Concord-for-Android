# Sourced by ctl.sh from runtime/. Keep probes separate from mutating startup checks.
diag_alive() {
  [ -f pid ] && read -r pid < pid || return 1
  case $pid in ""|*[!0-9]*) return 1;; esac
  [ -x "$B" ] && [ "$(readlink /proc/"$pid"/exe)" = "$(readlink -f "$B")" ]
}

metrics() (
  exec 2>/dev/null
  if ! diag_alive; then echo "-1 -1"; return; fi
  # Android Linux exposes starttime in USER_HZ (100), not kernel CONFIG_HZ.
  # Remove comm through its last closing parenthesis; starttime is then field 20.
  {
    cat /proc/uptime
    cat "/proc/$pid/stat"
    cat "/proc/$pid/status"
  } | kawk '
    NR==1 && $1 ~ /^[0-9]+[.][0-9]+$/ {now=$1}
    NR==2 && sub(/^.*[)] /, "") && $20 ~ /^[0-9]+$/ && now >= $20/100 && now != "" {age=int(now-$20/100)}
    $1=="VmRSS:" && $2 ~ /^[0-9]+$/ && $3=="kB" {rss=$2}
    END {printf "%.0f %.0f\n", (age=="" ? -1 : age), (rss=="" ? -1 : rss)}
  ' || echo "-1 -1"
)

diag_watch() {
  for shellpid in $(pidof sh); do
    case $shellpid in *[!0-9]*) continue;; esac
    args=$(tr "\000" "\n" < "/proc/$shellpid/cmdline") || continue
    [ "$args" != "$(printf "/system/bin/sh\n%s\nwatch\n%s" "$M/ctl.sh" "$pid")" ] || return 0
  done
  return 1
}

# listening() stages a sockets file. Instead feed owned inodes directly to awk.
diag_ports() {
  set -- - /proc/net/tcp /proc/net/udp
  for path in /proc/net/tcp6 /proc/net/udp6; do
    [ ! -r "$path" ] || set -- "$@" "$path"
  done
  expect6=0; has_ipv6_hooks && expect6=1
  for fd in /proc/"$pid"/fd/*; do readlink "$fd" || :; done |
    kawk -v mode="$mode" -v dual="$expect6" '
      FILENAME=="-" {if (sub(/^socket:\[/, "") && sub(/\]$/, "")) own[$0]=1; next}
      $10 in own {
        split($2,a,":"); port=toupper(a[2])
        if (FILENAME ~ /tcp6?$/ && $4=="0A") tcp[port]=1
        if (FILENAME ~ /udp6?$/ && $4=="07") udp[port]=1
      }
      END {
        if (udp["041D"] && tcp["041D"]) print "DNS：核心 1053 TCP / UDP 已监听"
        else if (udp["041D"] || tcp["041D"]) print "DNS：检测到本机 1053 监听（协议不完整）"
        else print "DNS：未检测到 1053 监听，请核对 DNS 设置"
        if (tcp["2382"]) print "控制面板：9090 正在监听"
        else print "控制面板：未检测到 9090 监听"
        if (tcp["1ED2"]) print "本地代理：7890 正在监听"
        else print "本地代理：未检测到 7890 监听"
        if (!tcp["2382"] || !tcp["1ED2"]) exit 1 # 9090, 7890
        if (mode=="redir" && !tcp["1ED4"]) exit 1
        if (mode=="tproxy" && !(tcp["1ED5"] && udp["1ED5"] && (!dual || (tcp["1ED6"] && udp["1ED6"])))) exit 1
      }
    ' "$@"
}

diag_routes() {
  case $mode in
    tun|tproxy)
      for f in 4 6; do
        [ "$f" = 4 ] || has_ipv6_hooks || continue
        if [ "$mode" = tun ]; then
          ip "-$f" rule show | grep -Eq "^$PREF:.*uidrange .*lookup $TABLE([[:space:]]|$)" || return 1
          ip "-$f" route show table "$TABLE" | grep -Eq "^default dev $T([[:space:]]|$)" || return 1
        else
          ip "-$f" rule show | grep -Eq "^8844:.*fwmark .*lookup 20884([[:space:]]|$)" || return 1
          ip "-$f" route show table 20884 | grep -Eq "^local (default|0.0.0.0/0|::/0) dev lo([[:space:]]|$)" || return 1
          tp_family "$f"; tout -C && tin -C && tp_clear -C || return 1
        fi
      done;;
    redir) ipt -C OUTPUT -p tcp -m owner --uid-owner 10000-99999 -j "$CHAIN";;
    *) return 1;;
  esac
}

diag_file() { [ ! -L "$1" ] && [ -f "$1" ] && [ -r "$1" ] && [ -s "$1" ]; }
diag_geo() {
  if [ -e "$ROOT/rules/$1" ] || [ -L "$ROOT/rules/$1" ]; then
    diag_file "$ROOT/rules/$1"
  else
    diag_file "$M/internal/rules/$1"
  fi
}
diag_rules() {
  diag_geo GeoSite.dat || return 1
  if [ "$mode" = tproxy ]; then
    cn_read && diag_file "$cndir/ipv4-cn-ip" && diag_file "$cndir/ipv6-cn-ip"
  else
    diag_geo geoip.metadb
  fi
}

diagnose() (
  exec 2>/dev/null
  case ${mode:-} in tun|tproxy|redir|mixed) echo "模式：$mode";; *) mode=unknown; echo "模式：未知";; esac
  online=no
  if diag_alive; then
    online=yes
    if grep -Fxq "$mode" running; then echo "服务：运行中"; else echo "服务：核心存在，运行标记异常"; fi
    if diag_watch; then echo "守护：运行中"; else echo "守护：未检测到，请检查启动日志"; fi
  else
    echo "服务：未运行"; echo "守护：不适用"
  fi
  if command -v net_info >/dev/null; then
    net_info | grep -E "^(DNS 接管|IPv4 DNS|系统 DNS|上次 TProxy)" || :
  fi
  if [ "$online" = yes ] && [ "$mode" = tproxy ]; then
    for family in 4 6; do
      [ -e "tp$family.out" ] || continue
      if [ -s "cn$family.undo" ]; then backend="iptables 分桶"
      elif [ -s "cn$family.ipset" ]; then backend=ipset
      else backend="未启用"; fi
      echo "IPv$family 国内绕过：$backend"
    done
  fi
  if [ -e paused ]; then echo "暂停：是"; else echo "暂停：否"; fi
  if [ -e "/sys/class/net/$T" ]; then
    echo "虚拟网卡：存在"
  elif [ "$mode" = tun ]; then echo "虚拟网卡：未检测到"; else echo "虚拟网卡：无需创建"; fi
  if [ "$online" = no ]; then
    echo "端口：服务未运行，跳过"; echo "路由：服务未运行，跳过"
  else
    if diag_ports; then echo "端口：核心监听正常"; else echo "端口：监听不完整或无法读取"; fi
    if [ "$mode" = mixed ]; then echo "路由：无需接管"
    elif [ -f paused ]; then echo "路由：暂停接管，跳过"
    elif diag_routes >/dev/null; then echo "路由：已检测到接管规则"
    else echo "路由：接管规则不完整或无法读取"; fi
  fi
  if pidof sing-box mihomo clash >/dev/null; then echo "冲突：检测到其他代理进程"
  elif [ -e "/sys/class/net/$T" ] && { [ "$online" = no ] || [ "$mode" != tun ]; }; then echo "冲突：虚拟网卡可能被占用"
  else echo "冲突：未发现常见冲突"; fi
  if diag_file "$ROOT/settings.yaml" && diag_file "$ROOT/config.yaml"; then echo "配置：文件可读（未校验语法）"
  else echo "配置：文件缺失、为空或不可读"; fi
  if diag_rules; then echo "规则：所需文件可读"; else echo "规则：文件或来源异常"; fi
)

safe_log() (
  exec 2>/dev/null
  [ "$#" = 1 ] || return 1
  case $1 in core|boot|check|upgrade) file=$L/$1.log;; *) return 1;; esac
  if ! diag_file "$file"; then echo "暂无可读日志"; return; fi
  # Never print source fields (even timestamps, prefixes or unknown lines).
  tail -c 65536 "$file" | tail -n 80 | kawk '
    {
      s=tolower($0)
      if (s ~ /cannot leave manager cgroup/) msg="启动：无法离开管理器进程组"
      else if (s ~ /reason=tun-missing/) msg="守护：虚拟网卡丢失"
      else if (s ~ /reason=core-exited/) msg="守护：核心已退出"
      else if (s ~ /reason=disabled/) msg="守护：模块已禁用"
      else if (s ~ /hot upgrade ok/) msg="升级：热升级完成"
      else if (s ~ /recovery incomplete/) msg="升级：恢复不完整，需重启"
      else if (s ~ /failed preflight/) msg="升级：预检查未通过"
      else if (s ~ /address already in use/) msg="监听：地址或端口被占用"
      else if (s ~ /permission denied|operation not permitted/) msg="系统：权限不足"
      else if (s ~ /configuration file .*test is successful|configuration test successful/) msg="配置：校验通过"
      else if (s ~ /parse config|invalid config|unmarshal|yaml:|module-owned fields/) msg="配置：解析或校验异常"
      else if (s ~ /routing failed/) msg="路由：接管失败"
      else if (s ~ /monitor failed/) msg="守护：启动失败"
      else if (s ~ /timeout|timed out/) msg="连接：超时"
      else if (s ~ /connection refused/) msg="连接：被拒绝"
      else if (s ~ /network is unreachable/) msg="连接：网络不可达"
      else if (s ~ /fatal|panic:|error|failed/) msg="错误：请检查本地日志"
      else if (s ~ /level=warn/) msg="警告：请检查本地日志"
      else if (s ~ /watch pid=/) msg="守护：正在启动"
      else if (s ~ /core pid=/) msg="核心：正在启动"
      else if (s ~ /listening at|listening on/) msg="监听：已启动"
      else if (s ~ /level=info/) msg="核心：常规信息"
      else next
      events[n++ % 20]=msg
    }
    END {
      if (!n) print "未识别到可安全展示的事件"
      for(i=(n>20?n-20:0);i<n;i++) print events[i%20]
    }
  ' || echo "无法读取日志"
)
