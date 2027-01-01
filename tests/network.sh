#!/bin/sh
# Isolated network simulation. Never call actual iptables, ip, or the Android binary.
set -eu
base=$PWD
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/internal/bin"
(cd tools/subctl && go build -o "$tmp/internal/bin/subctl" .)
cd "$tmp"
H=$tmp/cache; mkdir internal/rules "$H"
echo geo >internal/rules/GeoSite.dat; echo ip >internal/rules/geoip.metadb
echo invalid >cn.state
printf "%048d\n" 0 >secret
cp "$base/concord/defaults/config.yaml" profile.yaml
M=$PWD; D=$PWD; B=true; PREF=8843; TABLE=20883; T=ccord0; CHAIN=CCORD_REDIRECT
ROOT=$PWD; R=$PWD; LOG=$ROOT/logs; L=$LOG; mkdir -p "$LOG" "$ROOT/rules"
for file in "$base"/concord/scripts/*.sh; do . "$file"; done
fail() { exit 1; }
cn_set_bin() { return 1; }
mock_check() {
  if [ "$1" = "${reject:-}" ]; then
    [ -z "${inject_detail:-}" ] || echo private-detail >&2
    return 1
  fi
}
ip() { echo "ip $*" >>trace; mock_check "ip:$*"; }
tm() {
  echo "$tf $*" >>trace
  case "${no_addrtype:-}:$*" in true:*"-m addrtype "*) return 1;; esac
  mock_check "$tf:$*"
}
ipt() { echo "nat $*" >>trace; }
echo custom >rules/GeoSite.dat; echo custom >rules/geoip.metadb
stage_rules tun; cmp rules/GeoSite.dat "$H/GeoSite.dat"; cmp rules/geoip.metadb "$H/geoip.metadb"
: >rules/GeoSite.dat
if stage_rules tun 2>/dev/null; then exit 9; fi
rm rules/GeoSite.dat rules/geoip.metadb
for mode in tun tproxy; do
  echo "00 builtin" >cn.state; : >trace
  render "$mode"
  [ "$(grep -c "ipv6: false" candidate.yaml)" = 2 ]
  ! grep -q "7894" candidate.yaml || exit 13
  setup_net
  changed_hooks=; hook_action=-D; [ "$mode" != tun ] || hook_action=del; switch_hooks
  hook_action=-I; [ "$mode" != tun ] || hook_action=add; switch_hooks
  cleanup
  if grep -Eq "ip -6 |^6 " trace; then exit 14; fi
  grep -q "ip -4 rule add" trace
done
echo "PASS: default IPv4-only TUN and TProxy, listener, DNS, pause, resume and cleanup"
echo true >ipv6; : >trace
for mode in tun mixed redir tproxy; do
  if [ "$mode" = tproxy ]; then
    rm cn.state internal/rules/geoip.metadb
    echo v4 >internal/rules/ipv4-cn-ip; echo v6 >internal/rules/ipv6-cn-ip
  fi
  stage_rules "$mode"; cmp internal/rules/GeoSite.dat "$H/GeoSite.dat"
  render "$mode"
  grep -q GEOSITE,cn,DIRECT candidate.yaml
  grep -q GEOSITE,geolocation-!cn,Proxy candidate.yaml
  if [ "$mode" = tproxy ]; then
    grep -q RULE-SET,cc-v4,DIRECT candidate.yaml
    grep -q RULE-SET,cc-v6,DIRECT candidate.yaml
    ! grep -q GEOIP candidate.yaml || exit 3
    cmp internal/rules/ipv4-cn-ip "$H/providers/cc-v4.txt"; cmp internal/rules/ipv6-cn-ip "$H/providers/cc-v6.txt"
  else
    cmp internal/rules/geoip.metadb "$H/geoip.metadb"; test ! -e "$H/providers/cc-v4.txt"
    grep -q GEOIP,CN,DIRECT candidate.yaml
    ! grep -q cc-v candidate.yaml || exit 3
  fi
  grep -q "mixed-port: 7890" candidate.yaml
  internal/bin/subctl runtime-config >view
  grep -qx "mixed-port: 7890" view
  grep -q "enhanced-mode:" view
  if grep -q "secret:" view; then exit 19; fi
  cp candidate.yaml before-preflight
  render mixed preflight
  cmp before-preflight candidate.yaml
  if [ "$mode" = tproxy ]; then
    [ "$(grep -c "type: tproxy" candidate.yaml)" = 2 ]
    grep -q "enable: false" candidate.yaml
  else ! grep -q "type: tproxy" candidate.yaml || exit 2; fi
done
mode=tproxy
setup_net
[ "$(grep -c -- "-j TPROXY" trace)" = 4 ]
[ "$(grep -c -- "-m addrtype --dst-type LOCAL" trace)" = 2 ]
! grep -q -- "-o lo" trace || exit 18
for family in 4 6; do
  grep -q "^$family -I INPUT -i lo -m mark --mark $TPMARK -j MARK --set-xmark 0x0/0x40000000" trace
  grep -q "^$family -I OUTPUT -m owner --uid-owner 10000-99999" trace
  grep -q "^ip -$family rule add pref 8844" trace
done
cleanup
[ "$(grep -c -- "-D OUTPUT" trace)" = 2 ]
[ "$(grep -c "rule del pref 8844" trace)" = 2 ]
[ -z "$(ls tp* 2>/dev/null)" ]
: >trace
reject="6:-N CCORD_IN"
if setup_net; then exit 3; fi
cleanup
grep -q "4 -D OUTPUT" trace
! grep -q "6 -X CCORD_IN" trace || exit 4
[ -z "$(ls tp[46].* 2>/dev/null)" ]
grep -Fxq 'IPv6：无法创建 mangle 入站链 CCORD_IN' tproxy.error
unset reject
: >trace
no_addrtype=true
setup_net
test ! -e tproxy.error
for family in 4 6; do
  grep -Fxq "$family -A CCORD_OUT -m addrtype --dst-type LOCAL -j RETURN" trace
  grep -Fxq "$family -A CCORD_OUT -o lo -j RETURN" trace
done
cleanup
reject='4:-A CCORD_OUT -o lo -j RETURN'
if setup_net 2>diagnostic; then exit 15; fi
cleanup
grep -Fxq 'IPv4：本机地址绕过失败（addrtype LOCAL 和回环接口 lo 均不可用）' tproxy.error
unset no_addrtype reject
inject_detail=true
for step in DNS TPROXY MARK route fwmark INPUT PREROUTING OUTPUT; do
  case "$step" in
    DNS) reject='4:-A CCORD_OUT -p udp --dport 53 -j RETURN';;
    TPROXY) reject="4:-A CCORD_IN -p tcp -j TPROXY --on-ip 127.0.0.1 --on-port 7893 --tproxy-mark $TPMARK";;
    MARK) reject="4:-A CCORD_OUT -p udp -j MARK --set-xmark $TPMARK";;
    route) reject='ip:-4 route add local 0.0.0.0/0 dev lo table 20884'; step=20884;;
    fwmark) reject="ip:-4 rule add pref 8844 fwmark $TPMARK lookup 20884";;
    INPUT) reject="4:-I INPUT -i lo -m mark --mark $TPMARK -j MARK --set-xmark 0x0/0x40000000";;
    PREROUTING) reject="4:-I PREROUTING -i lo -m mark --mark $TPMARK -j CCORD_IN";;
    OUTPUT) reject='4:-I OUTPUT -m owner --uid-owner 10000-99999 -j CCORD_OUT';;
  esac
  if setup_net 2>diagnostic; then exit 16; fi
  cleanup
  grep -q "^IPv4：.*$step" tproxy.error
  grep -q private-detail diagnostic
  ! grep -q private-detail tproxy.error || exit 17
  [ -z "$(ls tp[46].* 2>/dev/null)" ]
done
unset reject inject_detail
setup_net; cleanup; test ! -e tproxy.error
echo "PASS: dynamic local bypass, per-stage diagnostics, rollback and recovery"
: >trace
mode=mixed; setup_net; cleanup
[ ! -s trace ]
mode=redir; setup_net; cleanup
grep -q "REDIRECT --to-ports 7892" trace
grep -q "nat -D OUTPUT" trace
echo "PASS: render, dual stack, partial failure, cleanup, mixed and redir"
unset reject
cmd() {
  # Simulate Binder rejecting inherited private files on standard descriptors.
  if [ -f /dev/fd/0 ] || [ -f /dev/fd/1 ] || [ -f /dev/fd/2 ]; then return 1; fi
  [ "${package_unavailable:-0}" = 0 ] || return 1
  case " $* " in
    *" -s "*) printf "%s\n" "package:android uid:1000" "package:com.shared uid:10001"; return;;
    *" -3 "*) printf "%s\n" "package:com.beta uid:10001" "package:com.alpha uid:10000" "package:com.second uid:110001"; return;;
  esac
  printf "%s\n" "package:com.alpha uid:10000" "package:com.beta uid:10001" "package:com.shared uid:10001" "package:com.last uid:99999" "package:android uid:1000"
}
app_catalog <profile.yaml >catalog 2>>upgrade.log
grep -qx "android 1000 system" catalog
grep -qx "com.shared 10001 system" catalog
grep -qx "com.beta 10001 user" catalog
[ "$(wc -l <catalog)" -eq 4 ]
printf "allow\nandroid\n" >apps
if ranges apps; then exit 8; fi
echo "PASS: system and user catalog, shared UID, low-UID exclusion"
printf 'allow\ncom.beta\n' > apps
: >trace; mode=tun
for log in boot.log upgrade.log; do
  setup_net <profile.yaml >>"$log" 2>&1
  grep -q "uidrange 10001-10001" trace
  cleanup; : >trace
done
printf "deny\ncom.beta\n" >apps
package_unavailable=1
if setup_net >>boot.log 2>&1; then exit 9; fi
[ ! -s trace ] && [ ! -s uid.ranges ] || exit 10
unset package_unavailable
echo "PASS: Binder descriptor isolation and fail-closed package lookup"
printf 'allow\ncom.beta\n' > apps
setup_net
grep -q "uidrange 10001-10001" trace
echo all >apps; cleanup
grep -q "ip -6 rule del pref 8843 uidrange 10001-10001" trace
printf 'deny\ncom.shared\n' > apps
: >trace; mode=tproxy; setup_net; cleanup
[ "$(grep -c -- "--uid-owner 10001-10001 -j RETURN" trace)" = 2 ]
: >trace; mode=redir; setup_net; cleanup
grep -q "nat -A CCORD_REDIRECT -m owner --uid-owner 10001-10001 -j RETURN" trace
printf 'allow\ncom.missing\n' >apps
if setup_net; then exit 7; fi
mode=mixed; setup_net
echo "PASS: UID filtering, shared IDs, saved cleanup, empty allow and Mixed bypass"
mode=tproxy; echo all >apps
awk 'BEGIN{for(i=0;i<1100;i++)printf "1.%d.%d.0/24\n",int(i/256),i%256}' >internal/rules/ipv4-cn-ip
awk 'BEGIN{for(i=0;i<400;i++)printf "240e:%x::/32\n",i}' >internal/rules/ipv6-cn-ip
cn_restore() { cat "$1" >>trace; }
echo "11 builtin" >cn.state; : >trace; setup_net; cleanup
awk '
  /^[46] -A CCORD_OUT -p (tcp|udp) --dport 53 -j RETURN$/ { dns[$1,$5]++ }
  /-g CCN_|-j MARK/ {
    if ($1 == 4 || $1 == 6) fam=$1
    if (dns[fam,"tcp"] != 1 || dns[fam,"udp"] != 1) exit 1
  }
  /^[46] -A CCORD_OUT/ { fam=$1 }
' trace
grep -q -- "-A CCORD_OUT -d 1.0.0.0/8 -g CCN_1" trace
grep -q -- "-A CCN_240e -d 240e:1::/32 -j RETURN" trace
grep -q -- "-X CCN_1" trace
grep -q -- "-A CCN_1 -p udp -j MARK" trace
echo "10 builtin" >cn.state; : >trace; setup_net; cleanup
! grep -q CCN_240e trace || exit 8
cn_fetch() { case "$1" in china.txt) cp internal/rules/ipv4-cn-ip "$2";; *) echo "::/0" >"$2";; esac; }
alive() { return 1; }
if (cn_change cn-update); then exit 9; fi
[ "$(cat cn.state)" = "10 builtin" ]
cn_fetch() { cp "internal/rules/ipv$fam-cn-ip" "$2"; }
cn_change cn-update; [ "$(cat cn.state)" = "10 a" ]
alive() { return 0; }; finish() { :; }; start() { grep -q "10 a" cn.state; }
if (cn_change cn-set 11); then exit 10; fi
[ "$(cat cn.state)" = "10 a" ]
echo "PASS: dual-stack CN buckets, single family, update validation and rollback"

(
  dns_install(){ :; }; dns_drop(){ :; } # Covered separately in dns.sh
  alive() { return 0; }; ready() { return 0; }
  echo all >apps; echo "00 builtin" >cn.state
  for mode in tun redir tproxy; do
    echo "$mode" >running; setup_net; : >trace
    toggle_proxy pause; test -f paused
    toggle_proxy pause
    toggle_proxy resume; test ! -e paused
    toggle_proxy resume
    case "$mode" in
      tun)
        test "$(wc -l <trace)" = 4
        for f in 4 6; do
          grep -q "ip -$f rule del pref 8843 uidrange 10000-99999" trace
          grep -q "ip -$f rule add pref 8843 uidrange 10000-99999" trace
        done;;
      redir)
        test "$(wc -l <trace)" = 2
        grep -q "nat -D OUTPUT" trace; grep -q "nat -I OUTPUT" trace;;
      tproxy)
        test "$(wc -l <trace)" = 4
        for op in -D -I; do
          : >trace
          reject="6:$op OUTPUT -m owner --uid-owner 10000-99999 -j CCORD_OUT"
          if [ "$op" = -D ]; then
            if (toggle_proxy pause); then exit 11; fi
            test ! -e paused; grep -q "^4 -I OUTPUT" trace
            unset reject; toggle_proxy pause
          else
            if (toggle_proxy resume); then exit 12; fi
            test -f paused; grep -q "^4 -D OUTPUT" trace
            unset reject; toggle_proxy resume
          fi
        done;;
    esac
    cleanup
  done
)
echo "PASS: pause/resume app hooks only, repeated calls and dual-stack rollback"
