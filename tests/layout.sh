#!/bin/sh
set -eu
base=$PWD
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
(cd tools/subctl && go build -o "$tmp/subctl" .)
mkdir -p "$tmp/root" "$tmp/module/internal/bin"
cp -R concord/scripts "$tmp/module/internal/"
mkdir -p "$tmp/module/META-INF/licenses"
touch "$tmp/module/META-INF/licenses/sample"
cp "$tmp/subctl" "$tmp/module/internal/bin/subctl"
cp concord/defaults/config.yaml "$tmp/module/internal/default-profile.yaml"
sed "s|D=/data/adb/concord-root|D=$tmp/root|;s|/data/adb/modules/|$tmp/modules/|g" module/customize.sh >"$tmp/install"
( ARCH=arm64; API=35; BOOTMODE=true; MODPATH=$tmp/module
  set_perm_recursive(){ :; }; set_perm(){ :; }; abort(){ exit 2; }; ui_print(){ :; }
  . "$tmp/install" )
test ! -e "$tmp/root/profile.yaml"
test ! -e "$tmp/module/META-INF"
cmp concord/defaults/config.yaml "$tmp/root/config.yaml"
test -s "$tmp/root/subscriptions/subs.json"
grep -q "^mode: tun" "$tmp/root/settings.yaml"
sed -i "s/^mode: tun$/mode: mixed/" "$tmp/root/settings.yaml"
"$tmp/subctl" state-export "$tmp/root" "$tmp/root/runtime"
sed -e "s|D=/data/adb/concord-root|D=$tmp/root|" -e "s|/system/bin/sh|/bin/sh|g" module/ctl.sh >"$tmp/module/ctl.sh"
(cd "$tmp"; sh module/ctl.sh status) | grep -q "Offline · mixed"
"$tmp/subctl" state-key "$tmp/root" >"$tmp/key"
sh "$tmp/module/ctl.sh" key | cmp - "$tmp/key"
control(){ sh "$tmp/module/ctl.sh" "$@"; }
mv "$tmp/root/runtime/mode" "$tmp/saved-mode"
control diagnose | grep -q "模式：未知"
test ! -e "$tmp/root/runtime/mode"
mv "$tmp/saved-mode" "$tmp/root/runtime/mode"
control pressure | grep -q "available"
test "$(control autostart-get)" = true
sed -i "/^autostart:/d" "$tmp/root/settings.yaml"
mkdir -p "$tmp/boot/internal/bin"
cp "$tmp/subctl" "$tmp/boot/internal/bin/"
sed -e "s|ROOT=/data/adb/concord-root|ROOT=$tmp/root|;s|/system/bin/sh|/bin/sh|g" -e 's/getprop sys.boot_completed/echo 1/;s/sleep 5/:/;s/2>\&1 \&$/2>\&1/' module/service.sh >"$tmp/boot/service.sh"
printf 'echo "$1" >>"${0%%/*}/called"\n' >"$tmp/boot/ctl.sh"
boot(){ sh "$tmp/boot/service.sh"; }
boot; grep -qx start "$tmp/boot/called"
touch "$tmp/root/runtime/running" "$tmp/root/runtime/paused"
control autostart-set false
test -f "$tmp/root/runtime/paused" && test -f "$tmp/root/runtime/running"
rm "$tmp/root/runtime/running" "$tmp/root/runtime/paused"
if control autostart-set invalid 2>/dev/null; then exit 1; fi
test "$(control autostart-get)" = false
boot; test "$(wc -l <"$tmp/boot/called")" -eq 1
sed -i 's/^autostart: false$/autostart: "false"/' "$tmp/root/settings.yaml"
if boot; then exit 1; fi
sed -i 's/^autostart: "false"$/autostart: false/' "$tmp/root/settings.yaml"
control autostart-set true; boot
test "$(wc -l <"$tmp/boot/called")" -eq 2
echo "PASS: autostart defaults, live toggle, disabled boot, invalid settings and re-enable"
control tune-get | grep -q inherit
test "$(control ipv6-get)" = false
test "$(control network-summary)" = "false true all 0 true"
control dns-share-set false
test "$(control dns-share-get)" = false
test "$(control network-summary)" = "false false all 0 true"
control dns-share-set true
test "$(control dns-share-get)" = true
control net-info | grep -q "DNS 接管"
control ipv6-set true
grep -qx true "$tmp/root/runtime/ipv6"
test "$(control ipv6-get)" = true
if control ipv6-set invalid 2>/dev/null; then exit 1; fi
tune=$(printf '%s' '{"mode":"gentle","limit":512,"margin":64,"interval":180,"tolerance":30}' | base64 | tr -d '\n')
control tune-set "$tune"
control tune-get | grep -q gentle
test "$(control ipv6-get)" = true
grep -q gentle "$tmp/root/runtime/tuning.json"
cmp concord/defaults/config.yaml "$tmp/root/config.yaml"
if control tune-set invalid 2>/dev/null; then exit 1; fi
control tune-get | grep -q gentle
id=$(control backup)
other=$(printf '%s' '{"mode":"off","limit":0,"margin":0,"interval":300,"tolerance":0}' | base64 | tr -d '\n')
control tune-set "$other"
control tune-get | grep -q off
control backups | grep -Fxq "$id"
sed -i "s/^mode: mixed$/mode: tun/" "$tmp/root/settings.yaml"
touch "$tmp/root/runtime/running"
if control ipv6-set false 2>/dev/null; then exit 1; fi
if control tune-set "$tune" 2>/dev/null; then exit 1; fi
control tune-get | grep -q off
if control restore "$id" 2>/dev/null; then exit 1; fi
rm "$tmp/root/runtime/running"
control restore "$id" >/dev/null
control tune-get | grep -q gentle
grep -qx mixed "$tmp/root/runtime/mode"
grep -qx "mode: mixed" "$tmp/root/settings.yaml"
test "$(control backups | wc -l)" -eq 2
printf "%s\n" "#!/bin/sh" "exit 0" >"$tmp/module/internal/bin/concord"
chmod +x "$tmp/module/internal/bin/concord"
test "$(control runtime-config)" = offline
(cd "$tmp/root/runtime"; echo "mixed-port: 7890" >candidate.yaml; echo "secret: PRIVATE" >>candidate.yaml
 "$tmp/subctl" runtime-config >view; grep -q "mixed-port: 7890" view; ! grep -q PRIVATE view || exit 8
 echo "secret: [PRIVATE" >candidate.yaml
 if "$tmp/subctl" runtime-config >view 2>&1; then exit 7; fi
 ! grep -q PRIVATE view || exit 8
 echo original >candidate.yaml)
control check
control log check | grep -q "配置：校验通过"
grep -qx original "$tmp/root/runtime/candidate.yaml"
test -z "$(find "$tmp/root/runtime" -name 'check.*')"
control metrics | grep -qx -- "-1 -1"
control diagnose | grep -q "服务：未运行"
if control app-icons "bad;pkg" 2>/dev/null; then exit 1; fi
echo "PASS: backup/restore dispatch, offline guard and isolated configuration check"
cp "$tmp/root/config.yaml" "$tmp/before"
sh "$tmp/module/ctl.sh" apps mixed all && exit 2 || :
cmp "$tmp/before" "$tmp/root/config.yaml"
echo tproxy >"$tmp/root/runtime/mode"
sh "$tmp/module/ctl.sh" apps tproxy deny org.example || { test ! -d "$tmp/root/runtime/lock"; }
"$tmp/subctl" state-export "$tmp/root" "$tmp/root/runtime"
grep -qx mixed "$tmp/root/runtime/mode"
mkdir -p "$tmp/legacy"
cp concord/defaults/config.yaml "$tmp/legacy/profile.yaml"
echo tun >"$tmp/legacy/mode"
printf "%048d\n" 0 >"$tmp/legacy/secret"
echo 1 >"$tmp/legacy/core.log"
sed -e "s|ROOT=/data/adb/concord-root|ROOT=$tmp/legacy|" -e "s|/system/bin/sh|/bin/sh|g" -e 's/getprop sys.boot_completed/echo 1/;s/sleep 5/:/;s/sleep 3/:/' module/service.sh >"$tmp/module/service.sh"
printf "%s\n" '#!/bin/sh' 'exit 0' >"$tmp/module/ctl.sh"
"$tmp/subctl" state-install "$tmp/legacy"
sh "$tmp/module/service.sh"
n=0; while [ -f "$tmp/legacy/.reset-request" ]; do sleep 0.1; n=$((n+1)); [ "$n" -lt 60 ]; done
test -s "$tmp/legacy/config.yaml" && test -s "$tmp/legacy"/backups/reset-*/previous/profile.yaml
test ! -f "$tmp/legacy/mode" && test ! -f "$tmp/legacy/secret"
test -s "$tmp/legacy/runtime/secret"
test -s "$tmp/legacy/settings.yaml"
echo "PASS: split settings, runtime isolation, failed edit and legacy boot reset"

# A staged upgrade must not replace the old config until reboot.
mkdir -p "$tmp/old/runtime"
echo oldlog >"$tmp/old/runtime/core.log"
cat >"$tmp/old/config.yaml" <<'YAML'
schema: 1
mode: tproxy
secret: "123456789012345678901234567890123456789012345678"
apps: {policy: deny, packages: [org.example]}
cn: {flags: "10", slot: builtin}
profile: |
    # user comment
    mode: rule
    rules: [MATCH]
subscriptions: {active: "", items: {}}
YAML
cp "$tmp/old/config.yaml" "$tmp/original"
sed "s|$tmp/root|$tmp/old|g" "$tmp/install" >"$tmp/staging"
( ARCH=arm64; API=35; BOOTMODE=true; MODPATH=$tmp/module
  set_perm_recursive(){ :; }; set_perm(){ :; }; abort(){ exit 2; }; ui_print(){ :; }
  . "$tmp/staging" )
cmp "$tmp/original" "$tmp/old/config.yaml"
test -f "$tmp/old/.reset-request"; test ! -e "$tmp/old/settings.yaml"
sed -i "s|$tmp/legacy|$tmp/old|g" "$tmp/module/service.sh"
sh "$tmp/module/service.sh"
n=0; while [ -f "$tmp/old/.reset-request" ]; do sleep 0.1; n=$((n+1)); [ "$n" -lt 60 ]; done
old=$tmp/old
cmp "$tmp/original" "$old"/backups/reset-*/previous/config.yaml
cmp concord/defaults/config.yaml "$old/config.yaml"
grep -qx "mode: tun" "$old/settings.yaml"
grep -qx "00 builtin" "$old/runtime/cn.state"
grep -qx all "$old/runtime/apps"
grep -qx oldlog "$old"/backups/reset-*/previous/runtime/core.log
! grep -q 12345678901234567890 "$old/settings.yaml"
echo "PASS: v0.9 archived at boot; stock defaults replace old profile"
cp "$old/config.yaml" "$tmp/edited"
echo "# keep local profile" >>"$tmp/edited"
cp "$tmp/edited" "$old/config.yaml"
"$tmp/subctl" state-export "$old" "$old/runtime"
echo mixed >"$old/runtime/mode"
"$tmp/subctl" state-save "$old" "$old/runtime"
cmp "$tmp/edited" "$old/config.yaml"
grep -qx "mode: mixed" "$old/settings.yaml"
"$tmp/subctl" state-export "$old" "$old/runtime"
echo tun >"$old/runtime/mode"
echo "# concurrent edit" >>"$old/settings.yaml"
if "$tmp/subctl" state-save "$old" "$old/runtime" 2>/dev/null; then exit 3; fi
grep -qx "# concurrent edit" "$old/settings.yaml"
grep -qx "mode: mixed" "$old/settings.yaml"
echo "PASS: manual edits survive WebUI saves, stale exports rejected"
cp "$old/settings.yaml" "$tmp/settings.before"
"$tmp/subctl" state-install "$old"
"$tmp/subctl" state-boot "$old"
cmp "$tmp/settings.before" "$old/settings.yaml"
cmp "$tmp/edited" "$old/config.yaml"
test ! -e "$old/.reset-request"
echo "PASS: same generation preserves settings and profile"
