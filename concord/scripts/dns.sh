# IPv4 DNS interception. Never match unmarked Root sockets (core upstreams).
dns6() { /system/bin/ip6tables -w 3 -t filter "$@"; }
dns_hook() { "$1" "$2" OUTPUT -p "$3" --dport 53 -j CCORD_DNS; }
dns_remove() (
  rc=0
  for bin do
    [ -f "dns.$bin" ] || continue
    for proto in tcp udp; do dns_hook "$bin" -D "$proto" 2>/dev/null || :; done
    if "$bin" -F CCORD_DNS && "$bin" -X CCORD_DNS; then
      rm -f "dns.$bin" || rc=1
    elif "$bin" -S >/dev/null 2>&1 && ! "$bin" -S CCORD_DNS >/dev/null 2>&1; then
      rm -f "dns.$bin" || rc=1
    else rc=1; fi
  done
  [ -f dns.dns6 ] || rm -f dns.pairs dns.pairs.next || rc=1
  exit "$rc"
)
dns_drop() { dns_remove dns6 ipt; }

# Only nudge Android to retry IPv4 on dual-DNS links. Never block an IPv6-only
# resolver or apply a blanket IPv6 ban. Bound the Binder service wait.
dns_pairs() {
  dumpsys -t 2 connectivity </dev/null 2>/dev/null | kawk '
    /Active default network:/ { id=$NF }
    /NetworkAgentInfo/ && id && index($0,"network{" id "}") && /DnsAddresses: / {
      found=1; sub(/^.*DnsAddresses: *\[/, ""); sub(/\].*$/, ""); gsub(/[ \/]/, "")
      n=split($0,a,","); for(i=1;i<=n;i++) if(a[i] ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) v4=1
      if(v4) for(i=1;i<=n;i++) {sub(/%.*/,"",a[i]); if(a[i] ~ /^[0-9a-fA-F:]+$/ && index(a[i],":")) print a[i]}
      exit
    } END { if (!found) exit 1 }'
}
dns_new() {
  "$1" -N CCORD_DNS || return 1
  printf "%s\n" "$scope" >"dns.$1" || { "$1" -X CCORD_DNS; return 1; }
}
dns_shared() {
  dns_bin=$1; dns_proto=$2; shift 2
  "$dns_bin" -A CCORD_DNS -p "$dns_proto" -m owner --uid-owner 0 -m mark --mark 0xf0000/0xf0000 "$@"
}
dns_install() (
  case "$mode" in tun|tproxy) :;; *) exit 0;; esac
  read -r policy_name <apps.active || exit 1
  scope=apps
  if [ "$policy_name" = all ] || grep -qx true shared-dns 2>/dev/null; then scope=shared; fi
  dns_new ipt || exit 1
  ipt -A CCORD_DNS -d 127.0.0.0/8 -j RETURN || exit 1
  for proto in tcp udp; do
    if [ "$scope" = shared ]; then
      dns_shared ipt "$proto" -j REDIRECT --to-ports 1053 || exit 1
    fi
    while read -r span; do
      ipt -A CCORD_DNS -p "$proto" -m owner --uid-owner "$span" -j REDIRECT --to-ports 1053 || exit 1
    done <uid.ranges || exit 1
    dns_hook ipt -I "$proto" || exit 1
  done
  [ "$scope" = shared ] || exit 0
  dns_refresh install
)

# Run under the control lock. The IPv4 NAT chain stays attached throughout.
dns_refresh() (
  # Resume installs rules before clearing its pause marker.
  [ "${1:-}" = install ] || [ ! -f paused ] || exit 0
  [ -s dns.ipt ] && read -r scope <dns.ipt && [ "$scope" = shared ] || exit 0
  if ! pairs=$(dns_pairs); then
    # Unknown network: drop stale rejects; never fail core startup for a missing dump.
    if [ -f dns.dns6 ]; then dns_remove dns6 || exit 1; fi
    [ "${1:-}" = install ] && exit 0
    exit 1
  fi
  if [ -f dns.dns6 ]; then
    if [ -n "$pairs" ] && [ -s dns.pairs ] && [ "$(cat dns.pairs)" = "$pairs" ]; then exit 0; fi
    dns_remove dns6 || exit 1
  fi
  [ -n "$pairs" ] || exit 0
  # A partial update must never be mistaken for an applied snapshot.
  rm -f dns.pairs || exit 1
  dns_new dns6 || exit 1
  trap 'dns_remove dns6 || :; exit 1' EXIT
  for proto in tcp udp; do
    for addr in $pairs; do
      dns_shared dns6 "$proto" -d "$addr" -j REJECT --reject-with icmp6-port-unreachable || exit 1
    done
    dns_hook dns6 -I "$proto" || exit 1
  done
  printf "%s\n" "$pairs" >dns.pairs.next && mv -f dns.pairs.next dns.pairs || exit 1
  trap - EXIT
)

# Poll cheap kernel hints in the existing watcher. Route metrics and interface
# counters are not events. Policy-only changes and DNS renewals get a periodic
# fallback even if Android does not expose the default route here.
dns_hint() {
  dns_now=
  if [ -r /proc/net/route ]; then
    while read -r iface dest gateway rest; do
      [ "$dest" != 00000000 ] || dns_now="$dns_now $iface:$gateway"
    done </proc/net/route
  fi
  if [ -r /proc/net/if_inet6 ]; then
    while read -r addr idx prefix scope6 flags iface; do
      dns_now="$dns_now $iface:$addr"
    done </proc/net/if_inet6
  fi
  if [ -r /proc/net/dev ]; then
    while IFS=: read -r iface rest; do dns_now="$dns_now $iface"; done </proc/net/dev
  fi
}

dns_request() { /system/bin/sh "$M/ctl.sh" dns-refresh "$pid"; }
dns_tick() {
  if [ -f paused ] || [ ! -s dns.ipt ] || ! read -r dns_scope <dns.ipt || [ "$dns_scope" != shared ]; then
    unset dns_last; dns_due=0; return 0
  fi
  dns_hint 2>/dev/null || :
  if [ "${dns_last-unseen}" != "$dns_now" ]; then
    dns_last=$dns_now; dns_due=1; return 0
  fi
  dns_due=$((${dns_due:-0} - 1))
  if [ "$dns_due" -le 0 ]; then
    # Retry once promptly, then throttle persistent failures (e.g. unavailable dumpsys).
    if dns_request >/dev/null 2>&1; then dns_due=12; dns_retry=0
    elif [ "${dns_retry:-0}" = 0 ]; then dns_due=1; dns_retry=1
    else dns_due=6; fi
  fi
}

net_info() (
  exec 2>/dev/null
  if command -v curl >/dev/null 2>&1; then
    if curl -q --version | grep -i "^Protocols:.* https\( \|$\)" >/dev/null; then echo "curl：支持 HTTPS"
    else echo "curl：未确认 HTTPS 支持"; fi
  else echo "curl：未找到，无法下载订阅、核心和国内 IP 列表"; fi
  mode=unknown; if [ -f running ]; then read -r mode <running || :; fi
  if diag_alive; then diag_ports | grep "^DNS：" || :; else echo "核心 DNS：服务未运行"; fi
  if [ -f paused ]; then echo "DNS 接管：已暂停"
  elif [ ! -f dns.ipt ]; then echo "DNS 接管：未安装"
  elif dns_hook ipt -C udp && dns_hook ipt -C tcp; then
    if grep -qx shared dns.ipt; then echo "DNS 接管：应用及系统解析器（特定标记）"; else echo "DNS 接管：仅所选 UID；系统代查可能绕过"; fi
    ipt -nvxL CCORD_DNS | kawk '$3=="REDIRECT" {hits+=$1} END {print "IPv4 DNS 重定向命中：" hits+0 "（本轮规则）"}'
  else echo "DNS 接管：规则不完整或无法读取"; fi
  if [ -e dns.dns6 ] && dns_hook dns6 -C udp && dns_hook dns6 -C tcp; then echo "系统 DNS：已启用双栈解析器 IPv4 回退"; else echo "系统 DNS：未启用 IPv4 回退"; fi
  echo "私人 DNS / 应用自带 DoH 不在接管范围"
  for family in 4 6; do
    prefix=ip; [ "$family" = 4 ] || prefix=ip6
    line="IPv$family 已注册扩展："
    for item in targets:TPROXY matches:owner matches:mark matches:addrtype matches:set; do
      key=${item#*:}; if grep -qx "$key" "/proc/net/${prefix}_tables_${item%:*}"; then line="$line $key"; fi
    done
    echo "$line（未列出不代表不支持）"
    if [ -s "cn$family.ipset" ]; then echo "IPv$family 国内绕过：ipset"; elif [ -f "cn$family.undo" ]; then echo "IPv$family 国内绕过：iptables 分桶"; fi
  done
  if tool=$(cn_set_bin); then
    echo "ipset 命令：$tool"
    if "$tool" list -name >/dev/null 2>&1; then
      echo "ipset 内核接口：可查询（实际绕过方式以各地址族为准）"
    else
      echo "ipset 内核接口：查询失败，请检查 LKM 和权限"
    fi
  else echo "ipset 命令：未发现，使用分桶回退"; fi
  if [ -s tproxy.error ]; then printf "上次 TProxy 错误："; head -n 1 tproxy.error; fi
  exit 0
)
