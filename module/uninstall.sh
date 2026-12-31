#!/system/bin/sh
/system/bin/sh "${0%/*}/ctl.sh" stop
echo "Profile and logs retained in /data/adb/concord-root"
