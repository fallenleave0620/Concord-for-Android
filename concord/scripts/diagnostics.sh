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

# Check all ports against the same process-owned socket snapshot.
diag_ports() {
  expect6=0
  if [ "${1:-}" = startup ]; then
    ipv6_enabled && expect6=1
  else
    has_ipv6_hooks && expect6=1
  fi
  set -- - /proc/net/tcp /proc/net/udp
  for path in /proc/net/tcp6 /proc/net/udp6; do
    [ ! -r "$path" ] || set -- "$@" "$path"
  done
  for fd in /proc/"$pid"/fd/*; do readlink "$fd" 2>/dev/null || :; done |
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
        if ((mode=="tun" || mode=="tproxy") && !(tcp["041D"] && udp["041D"])) exit 1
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

smoke_check() (
  exec 2>/dev/null
  echo "本机自检 · 不测试外网或节点可达性"
  if [ -d lock ]; then echo "控制锁存在，请稍后重试；持续存在请检查残留锁"; return 0; fi
  for item in subs.pending subs.old subs.next apps.old apps.next ranges.next cn.tmp; do
    [ ! -e "$item" ] || echo "发现临时状态：$item（未删除）"
  done
  if ! diag_alive; then
    echo "核心未运行或身份无法确认"
    for item in pid running paused own4 own6 ownredir tp4.out tp6.out dns.ipt dns.dns6; do
      [ ! -e "$item" ] || echo "待核查残留：$item"
    done
    return 0
  fi
  initial=$pid
  read -r mode < running || { echo "运行标记缺失"; return 0; }
  case "$mode" in tun|tproxy|redir|mixed) :;; *) echo "运行模式异常"; return 0;; esac
  label=内置; [ "$B" = "$M/internal/bin/concord" ] || label=${core_tag:-未知}
  echo "核心：$label · $mode · PID $pid"
  problems=0
  check_item() {
    title=$1; shift
    if "$@"; then echo "[通过] $title"; else echo "[异常或无法读取] $title"; problems=$((problems+1)); fi
  }
  check_item 守护进程 diag_watch
  check_item 核心监听 diag_ports
  check_item 规则数据 diag_rules
  if [ "$mode" = tun ]; then check_item 虚拟网卡 test -e /sys/class/net/ccord0; fi
  if [ -e paused ] || [ "$mode" = mixed ]; then
    echo "[跳过] 已暂停或手动代理，不检查自动接管"
  else
    check_item 接管路由 diag_routes
    check_item UID范围 test -s uid.ranges
    if [ "$mode" != redir ]; then
      for proto in tcp udp; do
        check_item "DNS IPv4 $proto" dns_hook ipt -C "$proto"
        if [ -e dns.dns6 ]; then check_item "DNS IPv6 回退 $proto" dns_hook dns6 -C "$proto"; fi
      done
    fi
  fi
  if ! diag_alive || [ "$initial" != "$pid" ] || [ -d lock ]; then echo "服务状态变化，请重试"; return 0; fi
  echo "异常或无法确认：$problems 项"
  return 0
)

safe_log() (
  exec 2>/dev/null
  [ "$#" = 1 ] || return 1
  case $1 in
    core|boot|check|upgrade) file=$L/$1.log;;
    previous) file=$L/core.previous.log;;
    *) return 1;;
  esac
  if ! diag_file "$file"; then echo "暂无可读日志"; return; fi
  # No raw messages, URLs, custom policy names or endpoints cross the bridge.
  # IDs correlate destinations within this window only. Keep failures separately.
  tail -c 262144 "$file" | tail -n 1200 | kawk '
    function route(s,    x,rule,action,port,addr,kind) {
      split(s,x,/ --> | match | using /)
      addr=x[2]; port=""
      if (match(addr,/:[0-9]+$/)) {
        port=RLENGTH<=6 ? substr(addr,RSTART+1)+0 : 0; addr=substr(addr,1,RSTART-1)
        port=(port>0 && port<=65535 ? ":" port : "")
      }
      kind=(addr ~ /^[0-9.]+$/ ? "IPv4" : index(addr,":") ? "IPv6" : "域名")
      if (!(addr in targets)) {serial++; targets[addr]=serial}
      rule=x[3]; sub(/[(].*/,"",rule)
      if (rule !~ /^(geosite|geoip|match|ruleset|rule-set|domain|domainsuffix|domainkeyword|domain-suffix|domain-keyword|ipcidr|ip-cidr|ipcidr6|processname|processpath|network|dstport|srcport)$/) rule="其他规则"
      if(x[3] ~ /^(geosite|geoip)[(](cn|private|geolocation-!cn)[)]$/)rule=x[3]
      action=(x[4] ~ /^direct( |$)/ ? "DIRECT 直连" : x[4] ~ /^reject(-drop)?( |$)/ ? "REJECT 拒绝" : x[4] ~ /^proxy( |$)/ ? "Proxy 代理组" : "自定义策略")
      return kind "#" targets[addr] port " · " toupper(rule) " → " action
    }
    function save(line,bad) {
      if(line==last && NR==lastNR+1){repeat[n]++;lastNR=NR;return}
      last=line; lastNR=NR; rows[++n]=line
      if(bad) errors[++ne]=n; else normal[++nn]=n
    }
    {
      s=tolower($0); if(!length(s)) next
      lv=(s ~ /\[(error|fatal)\]|level=(error|fatal)|panic:/ ? "错误" : s ~ /\[warn(ing)?\]|level=warn/ ? "警告" : "信息")
      proto=(s ~ /\[tcp\]/ ? "TCP " : s ~ /\[udp\]/ ? "UDP " : "")
      ctx=(s ~ /dns|lookup |resolver|resolve host/ ? "DNS" : s ~ /tls|x509|certificate/ ? "TLS" : s ~ /tproxy/ ? "TProxy" : s ~ /\[tun\]|ccord0|dev\/tun/ ? "TUN" : s ~ /provider/ ? "提供者" : "连接")
      msg=""; problem=1
      if (s ~ / service-event /) {
        problem=0
        if(s ~ / service-event paused$/) msg="已暂停自动接管，核心仍运行"
        else if(s ~ / service-event resumed$/) msg="已恢复自动接管"
        else if(s ~ / service-event stopped$/) msg="已执行停止服务"
        else if(s ~ / service-event ready-(tun|tproxy|mixed|redir)$/) {
          split(s,parts,"ready-");msg="服务就绪 · " toupper(parts[2])
        }
        else if(s ~ / service-event failed-check$/) {problem=1;msg="启动：配置预检失败，查看配置校验日志"}
        else if(s ~ / service-event failed-core$/) {problem=1;msg="启动：核心退出或监听未就绪"}
        else if(s ~ / service-event failed-route$/) {problem=1;msg="启动：路由接管失败"}
        else if(s ~ / service-event failed-dns$/) {problem=1;msg="启动：DNS 接管失败"}
        else if(s ~ / service-event failed-watch$/) {problem=1;msg="启动：守护进程失败"}
        else {hidden++;next}
      }
      else if (lv=="信息" && proto!="" && s ~ / --> [^ ]+ match [^ ]+ using .+/) {msg=route(s); problem=0}
      else if (s ~ /cannot leave manager cgroup/) msg="启动：无法离开管理器进程组"
      else if (s ~ /reason=tun-missing/) msg="守护：虚拟网卡丢失"
      else if (s ~ /reason=core-exited/) msg="守护：核心已退出"
      else if (s ~ /reason=disabled/) {msg="守护：模块已禁用";problem=0}
      else if (s ~ /hot upgrade waiting/) {msg="升级：等待管理器完成安装";problem=0}
      else if (s ~ /hot upgrade preflight/) {msg="升级：预检查中";problem=0}
      else if (s ~ /hot upgrade switching/) {msg="升级：切换模块目录";problem=0}
      else if (s ~ /hot upgrade deferred: timeout/) msg="升级：等待管理器超时，保留暂存版"
      else if (s ~ /hot upgrade deferred/) msg="升级：后台未提交，请检查暂存状态"
      else if (s ~ /hot upgrade ok/) {msg="升级：热升级完成";problem=0}
      else if (s ~ /not an isolated update|unknown install layout/) msg="升级：未识别到独立暂存目录"
      else if (s ~ /incompatible layout|incomplete live scripts|not an active userspace module/) msg="升级：模块布局不兼容或未启用"
      else if (s ~ /incompatible version/) msg="升级：版本不支持热升级"
      else if (s ~ /ambiguous service state|core still stopping/) msg="升级：无法确认旧核心已停止"
      else if (s ~ /new core failed to start/) msg="升级：新核心启动失败，尝试回退"
      else if (s ~ /recovery incomplete/) msg="升级：恢复不完整，重启前请检查安装目录"
      else if (s ~ /failed preflight/) msg="升级：预检查未通过"
      else if (s ~ /address already in use|listening at|listening on/) {
        problem=(s ~ /address already in use/);msg=(problem?"监听：地址或端口被占用":"监听：已启动")
        if(match(s,/:(1053|789[0234]|9090)([^0-9]|$)/)){p=substr(s,RSTART+1,4)+0;msg=msg " · " p}
      }
      else if (s ~ /permission denied|operation not permitted/) msg=ctx "：权限不足"
      else if (s ~ /configuration file .*test is successful|configuration test successful|^concord-check: ok$/) {msg="配置：校验通过";problem=0}
      else if (s ~ /module-owned fields/) msg="配置：请移除模块管理的端口、监听器或 TUN 字段"
      else if (s ~ /parse config|invalid config|unmarshal|yaml:|校验失败|无法解析|配置无效|concord-check: failed/) {
        msg="配置：解析或校验失败"
        if(match(s,/line [0-9]+/) && RLENGTH<=12)msg=msg " · 第 " (substr(s,RSTART+5,RLENGTH-5)+0) " 行"
      }
      else if (s ~ /routing failed|接管失败/) msg="路由：接管失败，请查看内核扩展与 DNS 状态"
      else if (s ~ /monitor failed/) msg="守护：启动失败"
      else if (s ~ /startup failed/) msg="启动：核心退出或监听未就绪"
      else if (s ~ /timeout|timed out|deadline exceeded/) msg=ctx "：超时"
      else if (s ~ /nxdomain|no such host|name or service not known/) msg="DNS：域名不存在或未解析"
      else if (s ~ /servfail|server misbehaving/) msg="DNS：上游解析失败"
      else if (s ~ /certificate|x509/) msg="TLS：证书校验异常"
      else if (s ~ /handshake/) msg=ctx "：握手异常"
      else if (s ~ /connection refused/) msg=ctx "：被拒绝"
      else if (s ~ /connection reset|broken pipe/) msg=ctx "：连接被重置或中断"
      else if (s ~ /network is unreachable|no route to host/) msg=ctx "：网络不可达"
      else if (s ~ /too many open files/) msg="系统：文件描述符耗尽"
      else if (s ~ /no space left/) msg="系统：存储空间不足"
      else if (s ~ /\[oom\]/) {problem=0;msg=(s~/eased/?"内存压力缓解":s~/report-only/?"温和保护，保留连接":s~/closed connections/?"主动保护，已关闭连接":s~/cannot start/?"内存保护启动失败":"内存压力预警")}
      else if (s ~ /watch pid=|core pid=|^running |^\[info\] started|开机自启已关闭/) {
        problem=0;msg=(s~/watch pid=/?"守护：启动":s~/core pid=/?"核心：正在启动":s~/开机自启已关闭/?"已关闭开机自启":"核心：已启动")
      }
      else if (lv!="信息" || s ~ /failed|error:/) msg=(ctx=="连接" && proto==""?"其他":ctx) "：未分类异常"
      else {hidden++;next}
      if(problem && lv=="信息") lv="错误"
      stamp=""
      if(match(s,/^([0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9][t ])?[0-2][0-9]:[0-5][0-9]:[0-5][0-9]/)) stamp=substr(s,1,RLENGTH) " "
      save(stamp "[" lv "] " proto msg,lv!="信息")
    }
    END {
      for(i=ne;i>0 && i>ne-30;i--) keep[errors[i]]=1
      for(i=nn;i>0 && i>nn-90;i--) keep[normal[i]]=1
      printf "窗口 %d 行 · 警告/错误 %d 组 · 信息 %d 组 · 略过 %d 行\n",NR,ne,nn,hidden
      for(i=n;i>0;i--)if(keep[i]) print rows[i] (repeat[i]?" ×" (repeat[i]+1):"")
      if(!n)print "没有可展示的事件。请检查日志级别，或查看本机诊断。"
    }
  ' || return 1
)
