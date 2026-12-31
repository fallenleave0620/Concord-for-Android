#!/bin/sh
set -eu
base=$PWD
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
(cd subscriptions && go build -o "$tmp/subctl" .)
mkdir -p "$tmp/root" "$tmp/module/internal/bin"
cp "$tmp/subctl" "$tmp/module/internal/bin/subctl"
cp module/config.yaml "$tmp/module/internal/default-profile.yaml"
sed "s|D=/data/adb/concord-root|D=$tmp/root|;s|/data/adb/modules/|$tmp/modules/|g" module/customize.sh >"$tmp/install"
( ARCH=arm64; API=35; BOOTMODE=true; MODPATH=$tmp/module
  set_perm_recursive(){ :; }; set_perm(){ :; }; abort(){ exit 2; }; ui_print(){ :; }
  . "$tmp/install" )
test ! -e "$tmp/root/profile.yaml"
grep -q "^# Concord Root" "$tmp/root/config.yaml"
sed -i "s/^mode: tun$/mode: mixed/" "$tmp/root/config.yaml"
"$tmp/subctl" state-export "$tmp/root" "$tmp/root/runtime"
sed -e "s|D=/data/adb/concord-root|D=$tmp/root|" -e "s|/system/bin/sh|/bin/sh|g" module/ctl.sh >"$tmp/module/ctl.sh"
(cd "$tmp"; sh module/ctl.sh status) | grep -q "Offline · mixed"
"$tmp/subctl" state-key "$tmp/root" >"$tmp/key"
sh "$tmp/module/ctl.sh" key | cmp - "$tmp/key"
cp "$tmp/root/config.yaml" "$tmp/before"
sh "$tmp/module/ctl.sh" apps mixed all && exit 2 || :
cmp "$tmp/before" "$tmp/root/config.yaml"
echo tproxy >"$tmp/root/runtime/mode"
sh "$tmp/module/ctl.sh" apps tproxy deny org.example || { test ! -d "$tmp/root/runtime/lock"; }
"$tmp/subctl" state-export "$tmp/root" "$tmp/root/runtime"
grep -qx mixed "$tmp/root/runtime/mode"
mkdir -p "$tmp/legacy"
cp module/config.yaml "$tmp/legacy/profile.yaml"
echo tun >"$tmp/legacy/mode"
printf "%048d\n" 0 >"$tmp/legacy/secret"
echo 1 >"$tmp/legacy/core.log"
sed -e "s|ROOT=/data/adb/concord-root|ROOT=$tmp/legacy|" -e "s|/system/bin/sh|/bin/sh|g" -e 's/getprop sys.boot_completed/echo 1/;s/sleep 5/:/;s/sleep 3/:/' module/service.sh >"$tmp/module/service.sh"
printf "%s\n" '#!/bin/sh' 'exit 0' >"$tmp/module/ctl.sh"
touch "$tmp/legacy/.migrate"
sh "$tmp/module/service.sh"
n=0; while [ -f "$tmp/legacy/.migrate" ]; do sleep 0.1; n=$((n+1)); [ "$n" -lt 60 ]; done
test -s "$tmp/legacy/config.yaml" && test -s "$tmp/legacy/backups/legacy/profile.yaml"
test ! -f "$tmp/legacy/mode" && test ! -f "$tmp/legacy/secret"
test -s "$tmp/legacy/runtime/secret"
echo "PASS: unified YAML, runtime isolation, failed edit and boot migration"
