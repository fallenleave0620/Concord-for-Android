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
diagnose >out
for msg in "服务：运行中" "守护：运行中" "端口：核心监听正常" "路由：已检测到接管规则" "规则：所需文件可读"; do grep -Fxq "$msg" out; done
grep -q "DNS：检测到" out
test "$(cat sockets)" = sentinel
if grep -q PRIVATE out; then exit 1; fi
: > "$ROOT/rules/GeoSite.dat"
rm mock/proc/23/fd/2382
diagnose >out
grep -q "规则：文件或来源异常" out; grep -q "端口：监听不完整" out
for kind in boot check upgrade core; do
  printf "PRIVATE\nlevel=error PRIVATE timeout\nPRIVATE address already in use\n" >"$L/$kind.log"
  safe_log "$kind" >out
  test "$(cat out)" = "连接：超时
监听：地址或端口被占用"
done
if safe_log ../core; then exit 1; fi
awk 'BEGIN {for(i=0;i<100;i++) print "level=info PRIVATE"}' >"$L/boot.log"
test "$(safe_log boot | grep -cx "核心：常规信息")" = 20
echo "PASS: offline diagnostics, metrics, socket ownership and log allowlist"
