#!/bin/sh
# Only fake module trees and stub services; never run an Android binary or touch real routes.
set -eu
base=$PWD
sandbox=$(mktemp -d); trap 'rm -rf "$sandbox"' EXIT
export sandbox
cd "$sandbox"
live=$sandbox/modules/concord_root; stage=$sandbox/modules_update/concord_root; D=$sandbox/concord-root
mkdir -p "$live" "$stage" "$D/runtime"
echo fixture >"$D/settings.yaml"; echo fixture >"$D/config.yaml"; D=$D/runtime
printf "%048d\n" 0 >"$D/secret"
echo mixed > "$D/mode"; echo original > "$D/subs.json"
sed "s|/data/adb|$sandbox|g; s|/system/bin/sh|/bin/sh|g" "$base/module/customize.sh" > install
cat >stubs <<'EOF'
alive(){ [ -s running ]; }

finish(){ rm -f running; pid=999999999; }
start(){
  [ ! -e reject ] || grep -q old "$M/internal/bin/concord" || exit 1
  cat "$M/README.md" >running
}
EOF
for dir in "$stage" "$live"; do
  label=new; code=1001; if [ "$dir" = "$live" ];then label=old;code=1000;fi
  mkdir -p "$dir/internal/dashboard" "$dir/webroot" "$dir/internal/bin" "$dir/internal/rules"
  for item in internal/dashboard/index.html webroot/index.html internal/rules/stamp internal/rules/GeoSite.dat internal/rules/geoip.metadb README.md action.sh service.sh uninstall.sh internal/default-profile.yaml; do echo "$label" >"$dir/$item"; done
  touch "$dir/skip_mount"
  printf "id=concord_root\nversionCode=%s\n" "$code" >"$dir/module.prop"
  mkdir -p "$dir/internal/scripts"
  for src in "$base"/concord/scripts/*.sh; do
    sed "s|/data/adb|$sandbox|g;s|/system/bin/sh|/bin/sh|g" "$src" >"$dir/internal/scripts/${src##*/}"
  done
  echo '. "$sandbox/stubs"' >>"$dir/internal/scripts/service.sh"
  sed -e "s|/data/adb|$sandbox|g;s|/system/bin/sh|/bin/sh|g" "$base/module/ctl.sh" > "$dir/ctl.sh"
  printf '%s\n' '#!/bin/sh' 'case "$1" in state-install|state-init|state-export|state-save) exit 0;; esac' '[ "$1" = render ] && [ "$#" -eq 1 ] || exit 1' 'echo "dns: {}"' "# $label" > "$dir/internal/bin/subctl"
  printf '%s\n' '#!/bin/sh' '[ "$1" = -t ] && [ ! -f invalid ]' "# $label" > "$dir/internal/bin/concord"
  chmod +x "$dir/ctl.sh" "$dir/internal/bin/concord" "$dir/internal/bin/subctl"
done
touch "$live/update"
apply(){
  ( ARCH=arm64; API=35; BOOTMODE=true; MODPATH=$stage
    set_perm_recursive(){ :; }; set_perm(){ :; }; abort(){ exit 2; }; ui_print(){ echo "$*"; }
    . ./install ) >messages
  test ! -d "$D/lock" && test ! -d "$live/.concord-hot"
  test -e "$live/update" && test "$(cat "$D/subs.json")" = original
  grep -q new "$stage/internal/bin/concord"
}
sed -i s/1000/900/ "$live/module.prop"
apply; grep -q unavailable messages; grep -q old "$live/internal/bin/concord"
sed -i s/900/1000/ "$live/module.prop"
touch "$live/disable"; apply; grep -q old "$live/internal/bin/concord"; rm "$live/disable"
echo old > "$D/running"
mv "$live/internal" "$sandbox/previous"
apply; grep -q unavailable messages; test "$(cat "$D/running")" = old
mv "$sandbox/previous" "$live/internal"
for flag in invalid reject; do
  touch "$D/$flag"; apply; grep -q unavailable messages
  test "$(cat "$D/running")" = old; test "$(cat "$live/webroot/index.html")" = old
  grep -q old "$live/internal/bin/subctl"; rm "$D/$flag"
done
apply; grep -q "Updated live" messages; test "$(cat "$D/running")" = new
test "$(cat "$live/webroot/index.html")" = new; grep -q new "$live/internal/bin/subctl"
rm "$D/running"; apply; grep -q "Updated live" messages; test ! -f "$D/running"
echo "PASS: staged upgrade, disabled, preflight, rollback, live WebUI, offline state"
