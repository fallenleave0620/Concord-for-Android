#!/bin/sh
# Only shell substitutes: never issue netlink or netfilter commands.
set -eu
base=$PWD
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
# Run the real path resolver against an isolated replica of the installed LKM.
mkdir -p module/bin ksu/bin system
sed -e "s|/data/adb/modules/ipset|$tmp/module|g" -e "s|/system/bin/ipset /system/xbin/ipset /vendor/bin/ipset|$tmp/system/ipset|" "$base/concord/scripts/rules.sh" > resolver.sh
(
  . ./resolver.sh
  echo id=ipset >module/module.prop
  touch module/bin/ipset system/ipset; chmod 755 module/bin/ipset system/ipset
  ln -s "$tmp/module/bin/ipset" ksu/bin/ipset
  test "$(cn_set_bin)" = "$tmp/module/bin/ipset"
  for flag in disable remove; do
    touch "module/$flag"
    test "$(cn_set_bin)" = "$tmp/system/ipset"
    test "$(cn_set_bin cleanup)" = "$tmp/module/bin/ipset"
    rm "module/$flag"
  done
  chmod 644 module/bin/ipset; test "$(cn_set_bin)" = "$tmp/system/ipset"
  chmod 755 module/bin/ipset; echo id=other >module/module.prop
  rm system/ipset; mkdir system/ipset
  if cn_set_bin; then exit 1; fi
)
echo "PASS: GKI module discovery, disabled/pending removal and system fallback"
M=$PWD; mkdir -p internal/rules
TPMARK=0x40000000/0x40000000
. "$base/concord/scripts/network.sh"
. "$base/concord/scripts/rules.sh"
kawk() { awk "$@"; }
cn_set_bin() { [ "$reject" != absent ] && echo fake_ipset; }
cn_restore() { cat "$1" >>buckets; }
tm() { echo "$*" >>hooks; [ "$reject" != match ]; }
fake_ipset() {
  echo "$*" >>commands
  case "$1" in
    create) [ "$reject" != collision ] || return 1; : >"$2";;
    restore) cat >restore; [ "$reject" != load ];;
    destroy) [ "$reject" != busy ] || return 1; rm "$2";;
    list) echo "$busy_name";;
    *) exit 3;;
  esac
}
awk 'BEGIN{for(i=0;i<1100;i++)printf "1.%d.%d.0/24\n",int(i/256),i%256}' >internal/rules/ipv4-cn-ip
awk 'BEGIN{for(i=0;i<400;i++)printf "240e:%x::/32\n",i}' >internal/rules/ipv6-cn-ip
echo "11 builtin" >cn.state
reject=none
tf=4; cn_apply; read -r boot v4 < cn4.ipset
grep -qx "create $v4 hash:net family inet hashsize 4096 maxelem 32768" commands
grep -qx -- "-A CCORD_OUT -m set --match-set $v4 dst -j RETURN" hooks
test "$(wc -l <restore)" -eq 1100
tf=6; cn_apply; read -r boot v6 < cn6.ipset
grep -qx "create $v6 hash:net family inet6 hashsize 4096 maxelem 32768" commands
grep -qx "add $v6 240e:1::/32" restore
test "$(wc -l <restore)" -eq 400; test ! -e buckets
touch tp6.out
tp_del 6
test ! -e "$v6"; test ! -e cn6.ipset; test -e "$v4"
tf=6; cn_apply; read -r boot v6 <cn6.ipset
busy_name=$v4; reject=busy
if cn_set_cleanup 4; then exit 4; fi
test -s cn4.ipset; reject=none; cn_set_cleanup 4
test -f "$v6"; test ! -e "$v4"; cn_set_cleanup 6
test ! -e "$v6"; test ! -e cn6.ipset
for reject in absent collision load match; do
  : >commands; : >buckets; : >hooks
  tf=4; cn_apply
  grep -q CCN_1 buckets; test ! -e cn4.ipset
  case "$reject" in
    absent) test ! -s commands;;
    collision) test "$(wc -l <commands)" -eq 1; grep -q "^create " commands;;
    load|match) grep -q "^destroy CCORD4_" commands;;
  esac
  rm cn4.undo
done
: >commands; echo "$boot THIRD_PARTY" >cn4.ipset
if cn_set_cleanup 4; then exit 5; fi
test ! -s commands
echo "old-boot $v4" >cn4.ipset; cn_set_cleanup 4
test ! -s commands; test ! -e cn4.ipset
echo "00 builtin" >cn.state; reject=none; cn_apply; test ! -s commands
echo "PASS: isolated ipset families, collisions, failure fallback and ownership"
