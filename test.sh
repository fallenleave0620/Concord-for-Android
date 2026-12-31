#!/bin/sh
# Isolated network simulation. Never call actual iptables, ip, or the Android binary.
set -eu
base=$PWD
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
printf "%048d\n" 0 >secret
cp "$base/module/config.yaml" profile.yaml
D=$PWD; B=true; PREF=8843; TABLE=20883; T=ccord0; CHAIN=CCORD_REDIRECT
sed -n '/^valid()/,/^start() {/p' "$base/module/ctl.sh" | sed '$d' >funcs
. ./funcs
fail() { exit 1; }
ip() { echo "ip $*" >>trace; }
tm() { echo "$tf $*" >>trace; [ "$tf:$*" != "${reject:-}" ]; }
ipt() { echo "nat $*" >>trace; }
for mode in tun mixed redir tproxy; do
  render "$mode"
  grep -q "mixed-port: 7890" candidate.yaml
  if [ "$mode" = tproxy ]; then
    [ "$(grep -c "type: tproxy" candidate.yaml)" = 2 ]
    grep -q "enable: false" candidate.yaml
  else ! grep -q "type: tproxy" candidate.yaml || exit 2; fi
done
mode=tproxy
setup_net
[ "$(grep -c -- "-j TPROXY" trace)" = 4 ]
for family in 4 6; do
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
[ -z "$(ls tp* 2>/dev/null)" ]
: >trace
mode=mixed; setup_net; cleanup
[ ! -s trace ]
mode=redir; setup_net; cleanup
grep -q "REDIRECT --to-ports 7892" trace
grep -q "nat -D OUTPUT" trace
echo "PASS: render, dual stack, partial failure, cleanup, mixed and redir"
