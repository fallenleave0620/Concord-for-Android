#!/bin/sh
set -eu
base=$PWD/concord/scripts
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
ROOT=$tmp; M=$tmp/module; L=$tmp/logs; B=$M/core
mkdir -p "$M/internal/rules" "$L" "$ROOT/rules" "$ROOT/runtime"
cd "$ROOT/runtime"
mkdir -p mock/proc/23/fd mock/proc/99 mock/proc/net mock/sys/class/net/ccord0
sed -e 's|/proc/|mock/proc/|g;s|/sys/|mock/sys/|g' "$base/diagnostics.sh" >diagnostics.sh
. "$base/network.sh"
. "$base/rules.sh"
. ./diagnostics.sh
kawk() { awk "$@"; }
pidof() { case $1 in sh) echo 99;; *) return 1;; esac; }
ip() {
  case "$*" in
    -[46]" rule show") echo "8843: from all uidrange 10000-99999 lookup 20883";;
    -[46]" route show table 20883") echo "default dev ccord0 scope link";;
    *) return 1;;
  esac
}
mode=tun
test "$(metrics)" = "-1 -1"
: >paused
diagnose >out
grep -qx "暂停：是" out; grep -q "配置：文件缺失" out
grep -q "规则：文件或来源异常" out
echo 23 >pid; echo tun >running
cp /bin/true "$B"; ln -s "$B" mock/proc/23/exe
printf '/system/bin/sh\000%s\000watch\00023\000' "$M/ctl.sh" > mock/proc/99/cmdline
echo "200.75 0.00" > mock/proc/uptime
awk 'BEGIN {printf "23 (a ) b) S "; for(i=4;i<22;i++) printf "0 "; print 10050}' >mock/proc/23/stat
echo "VmRSS: 123456 kB" > mock/proc/23/status
test "$(metrics)" = "100 123456"
: >mock/proc/23/status
test "$(metrics)" = "100 -1"
for proto in tcp tcp6 udp udp6; do : >mock/proc/net/$proto; done
for port in 2382 1ED2; do
  ln -s "socket:[1$port]" "mock/proc/23/fd/$port"
  echo "0: 0:$port 0 0A 0 0 0 0 0 1$port" >>mock/proc/net/tcp
done
for file in "$ROOT/settings.yaml" "$ROOT/config.yaml" "$M/internal/rules/GeoSite.dat" "$M/internal/rules/geoip.metadb"; do echo PRIVATE >"$file"; done
echo sentinel > sockets
diagnose >out
grep -qx "路由：暂停接管，跳过" out
grep -q "DNS：未检测到" out
ln -s "socket:[1444]" mock/proc/23/fd/1053
echo "0: 0:041D 0 07 0 0 0 0 0 1444" >>mock/proc/net/udp
rm paused
diag_alive
if diag_ports >/dev/null; then exit 1; fi
echo "0: 0:041D 0 0A 0 0 0 0 0 1445" >>mock/proc/net/tcp
if diag_ports >/dev/null; then exit 1; fi # not owned by this PID
ln -s "socket:[1445]" mock/proc/23/fd/1053tcp
diag_ports startup >/dev/null
(
  mode=tproxy; echo true >ipv6
  for port in 1ED5 1ED6; do
    if diag_ports startup >/dev/null; then exit 1; fi
    for proto in tcp udp; do
      state=0A; [ "$proto" != udp ] || state=07
      ln -s "socket:[2$port$state]" "mock/proc/23/fd/$port$state"
      echo "0: 0:$port 0 $state 0 0 0 0 0 2$port$state" >>mock/proc/net/$proto
    done
  done
  diag_ports startup >/dev/null
)
diagnose >out
for msg in "服务：运行中" "守护：运行中" "端口：核心监听正常" "路由：已检测到接管规则" "规则：所需文件可读"; do grep -Fxq "$msg" out; done
grep -q "DNS：核心 1053" out
echo 10000-99999 >uid.ranges
dns_hook() { return 0; }
smoke_check >smoke
grep -q "异常或无法确认：0 项" smoke
dns_hook() { return 1; }
smoke_check >smoke
grep -q "异常或无法确认：2 项" smoke
test "$(cat sockets)" = sentinel
if grep -q PRIVATE out; then exit 1; fi
: > "$ROOT/rules/GeoSite.dat"
rm mock/proc/23/fd/2382
diagnose >out
grep -q "规则：文件或来源异常" out; grep -q "端口：监听不完整" out
for kind in boot check upgrade core; do
  printf "PRIVATE\nlevel=error PRIVATE timeout\nPRIVATE address already in use\n" >"$L/$kind.log"
  safe_log "$kind" >out
  grep -Fq "[错误] 连接：超时" out
  grep -Fq "[错误] 监听：地址或端口被占用" out
  if grep -q PRIVATE out; then exit 1; fi
done
if safe_log ../core || safe_log core extra; then exit 1; fi
cat >"$L/core.previous.log" <<'END'
[INFO] [TCP] 198.18.0.1:10000 --> PRIVATE.example:443 match GeoSite(geolocation-!cn) using Proxy
[INFO] [TCP] 198.18.0.1:10001 --> PRIVATE.example:443 match GeoSite(geolocation-!cn) using Proxy
[INFO] [UDP] 198.18.0.1:10002 --> 192.0.2.1:53 match GeoIP(cn) using DIRECT
[INFO] [TCP] 198.18.0.1:10000 --> PRIVATE.example:80 match DomainSuffix(PRIVATE) using PRIVATE
[WARNING] [DNS] lookup https://PRIVATE/?token=PRIVATE: i/o timeout
[ERROR] [TCP] dial PRIVATE: connection refused
[INFO] mixed proxy listening at: 127.0.0.1:7890
[ERROR] yaml: line 26: PRIVATE
01:23:45 [WARNING] PRIVATE
END
safe_log previous >out
grep -Fq "TCP 域名#1:443 · GEOSITE(GEOLOCATION-!CN) → Proxy 代理组 ×2" out
grep -Fq "UDP IPv4#2:53 · GEOIP(CN) → DIRECT 直连" out
grep -Fq "域名#1:80 · DOMAINSUFFIX → 自定义策略" out
grep -Fq "[警告] DNS：超时" out
grep -Fq "[错误] TCP 连接：被拒绝" out
grep -Fq "监听：已启动 · 7890" out
grep -Fq "第 26 行" out
grep -Fq "01:23:45 [警告]" out
if grep -Eq "PRIVATE|192.0.2.1|198.18|127.0|token" out; then exit 1; fi
awk 'BEGIN {print "[ERROR] tls handshake timeout";for(i=0;i<300;i++) print "[INFO] [TCP] local --> site" i ":443 match Match using Proxy"}' >"$L/core.log"
safe_log core >out
grep -q "TLS：超时" out
test "$(grep -c TCP out)" = 90
rm "$L/boot.log"; ln -s "$L/core.log" "$L/boot.log"
test "$(safe_log boot)" = "暂无可读日志"
echo "PASS: offline diagnostics, metrics, socket ownership and log allowlist"
