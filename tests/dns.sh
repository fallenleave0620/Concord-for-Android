#!/bin/sh
set -eu
base=$PWD
dir=$(mktemp -d); trap 'rm -rf "$dir"' EXIT
cd "$dir"
. "$base/concord/scripts/dns.sh"
. "$base/concord/scripts/service.sh"
kawk(){ awk "$@"; }
dumpsys(){ echo "Active default network: 102"; echo "NetworkAgentInfo{network{101} DnsAddresses: [/2001:db8::9,/192.0.2.3]"; echo "NetworkAgentInfo{network{102} DnsAddresses: [$servers]"; }
ipt(){ echo "v4 $*" >>trace; [ "${bad:-}" != "$1:$2" ]; }
dns6(){ echo "v6 $*" >>trace; }
servers="/fe80::1%wlan0,/192.0.2.1"
mode=tun; echo deny >apps.active; echo 10308-10308 >uid.ranges
dns_install; grep -qx apps dns.ipt
grep -q -- "--uid-owner 10308-10308 -j REDIRECT" trace
if grep -qE "v6|--uid-owner 0 " trace; then exit 1; fi
dns_drop; test ! -e dns.ipt
echo true >shared-dns; mode=tproxy; : >trace; dns_install
grep -qx shared dns.ipt; grep -qx shared dns.dns6
grep -q -- "--uid-owner 0 -m mark --mark 0xf0000/0xf0000 -d fe80::1 -j REJECT" trace
if grep -q 2001:db8 trace; then exit 1; fi
alive(){ return 0; }; ready(){ return 0; }; switch_hooks(){ :; }; M=$dir; echo tproxy >running
toggle_proxy pause; test ! -f dns.ipt; test ! -f dns.dns6
toggle_proxy resume; test -s dns.ipt; test -s dns.dns6; dns_drop
echo all >apps.active; echo false >shared-dns; servers="/2001:db8::1"; : >trace
dns_install; grep -qx shared dns.ipt; test ! -e dns.dns6; dns_drop
bad=-I:OUTPUT; if dns_install; then exit 2; fi; dns_drop; test ! -e dns.ipt
bad=-N:CCORD_DNS; : >trace; if dns_install; then exit 3; fi; dns_drop; test "$(wc -l <trace)" = 1
mode=mixed; dns_install; mode=redir; dns_install; test ! -e dns.ipt
echo "PASS: scoped DNS, netd mark, dual resolver retry, pause, cleanup and collision"
