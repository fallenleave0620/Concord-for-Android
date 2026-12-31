#!/system/bin/sh
[ "$ARCH" = arm64 ] || abort "Android arm64 required"
[ "$API" -ge 24 ] || abort "Android API 24+ required"
D=/data/adb/concord-root
ui_print "- Concord Root: disable NetProxy / other VPNs first"
umask 077
mkdir -p "$D/home/providers" || abort "Cannot create data directory"
chmod 700 "$D" "$D/home"
[ -s "$D/profile.yaml" ] || cp "$MODPATH/config.yaml" "$D/profile.yaml" || abort "Profile error"
[ -s "$D/mode" ] || echo tun > "$D/mode"
if [ ! -s "$D/secret" ]; then
  od -An -N24 -tx1 /dev/urandom | tr -d " \n" > "$D/secret"
  [ "$(wc -c < "$D/secret")" -eq 48 ] || abort "Secret generation failed"
  echo >> "$D/secret"
fi
set_perm_recursive "$MODPATH" 0 0 0755 0644
set_perm "$MODPATH/concord" 0 0 0755
set_perm "$MODPATH/subctl" 0 0 0755
for s in "$MODPATH"/*.sh; do set_perm "$s" 0 0 0755; done
ui_print "- Profile: $D/profile.yaml (preserved on upgrade)"
ui_print "- Reboot, then use Action / WebUI"
