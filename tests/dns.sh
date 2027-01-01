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

bad=; mode=tun; servers="/192.0.2.3,/2001:db8::a"
dns_install; : >trace; dns_refresh; test ! -s trace
servers="/192.0.2.3,/2001:db8::b"; dns_refresh
grep -q "v6 -X CCORD_DNS" trace; grep -q -- "-d 2001:db8::b" trace
! grep -q "^v4" trace || exit 4
servers="/2001:db8::b"; dns_refresh; test ! -e dns.dns6; test ! -e dns.pairs; test -s dns.ipt
dns6(){ echo "v6 $*" >>trace; [ "${bad:-}" != "$1:$2" ]; }
servers="/192.0.2.3,/2001:db8::b"; bad=-I:OUTPUT
if dns_refresh; then exit 5; fi
test ! -f dns.dns6; test ! -f dns.pairs; test -s dns.ipt
bad=; dns_refresh; grep -qx 2001:db8::b dns.pairs
dns_hint(){ dns_now=$link; }
dns_request(){ calls=$((calls+1)); [ "$busy" = 0 ]; }
calls=0; link=wifi; busy=0; dns_tick; dns_tick; test "$calls" = 1
link=offline; dns_tick; link=cell; dns_tick; test "$calls" = 1
busy=1; dns_tick; busy=0; dns_tick; test "$calls" = 3
for i in 1 2 3 4 5 6 7 8 9 10 11; do dns_tick; done
test "$calls" = 3; dns_tick; test "$calls" = 4
: >paused; : >trace; servers="/2001:db8::b"; dns_refresh; test ! -s trace
dns_tick; dns_tick; test "$calls" = 4; rm paused; dns_drop
echo "PASS: shared DNS handover, IPv6-only safety, retry, debounce and fallback"
