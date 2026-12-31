#!/bin/sh
# Only fake module trees and stub services; never run an Android binary or touch real routes.
set -eu
base=$PWD
sandbox=$(mktemp -d); trap 'rm -rf "$sandbox"' EXIT
export sandbox
cd "$sandbox"
live=$sandbox/modules/concord_root; stage=$sandbox/modules_update/concord_root; D=$sandbox/concord-root
mkdir -p "$live" "$stage" "$D/runtime"
echo fixture >"$D/config.yaml"; D=$D/runtime
printf "%048d\n" 0 >"$D/secret"
echo mixed > "$D/mode"; echo original > "$D/subs.json"
sed "s|/data/adb|$sandbox|g; s|/system/bin/sh|/bin/sh|g" "$base/module/customize.sh" > install
cat >stubs <<'EOF'
alive(){ [ -s running ]; }

finish(){ rm -f running; pid=999999999; }
start(){
  [ ! -e reject ] || grep -q old "$M/concord" || exit 1
  cat "$M/README.md" >running
}
EOF
for dir in "$stage" "$live"; do
  label=new; code=801; if [ "$dir" = "$live" ];then label=old;code=800;fi
  mkdir "$dir/ui" "$dir/webroot" "$dir/licenses" "$dir/cn"
  for item in concord subctl ui/index.html webroot/index.html cn/stamp licenses/doc Zashboard.source root-tun.patch README.md action.sh service.sh uninstall.sh config.yaml; do echo "$label" >"$dir/$item"; done
  touch "$dir/skip_mount"
  printf "id=concord_root\nversionCode=%s\n" "$code" >"$dir/module.prop"
  sed -e "s|/data/adb|$sandbox|g" -e '/^hot_upgrade() {/i . "$sandbox/stubs"' "$base/module/ctl.sh" > "$dir/ctl.sh"
  printf '%s\n' '#!/bin/sh' 'case "$1" in state-init|state-export|state-save) exit 0;; esac' '[ "$1" = render ] && [ "$#" -eq 1 ] || exit 1' 'echo "dns: {}"' "# $label" > "$dir/subctl"
  printf '%s\n' '#!/bin/sh' '[ "$1" = -t ] && [ ! -f invalid ]' "# $label" > "$dir/concord"
  chmod +x "$dir/ctl.sh" "$dir/concord" "$dir/subctl"
done
touch "$live/update"
apply(){
  ( ARCH=arm64; API=35; BOOTMODE=true; MODPATH=$stage
    set_perm_recursive(){ :; }; set_perm(){ :; }; abort(){ exit 2; }; ui_print(){ echo "$*"; }
    . ./install ) >messages
  test ! -d "$D/lock" && test ! -d "$live/.concord-hot"
  test -e "$live/update" && test "$(cat "$D/subs.json")" = original
  grep -q new "$stage/concord"
}
touch "$live/disable"; apply; grep -q old "$live/concord"; rm "$live/disable"
echo old > "$D/running"
for flag in invalid reject; do
  touch "$D/$flag"; apply; grep -q unavailable messages
  test "$(cat "$D/running")" = old; test "$(cat "$live/webroot/index.html")" = old
  grep -q old "$live/subctl"; rm "$D/$flag"
done
apply; grep -q "Updated live" messages; test "$(cat "$D/running")" = new
test "$(cat "$live/webroot/index.html")" = new; grep -q new "$live/subctl"
rm "$D/running"; apply; grep -q "Updated live" messages; test ! -f "$D/running"
echo "PASS: staged upgrade, disabled, preflight, rollback, live WebUI, offline state"
