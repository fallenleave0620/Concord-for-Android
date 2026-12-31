#!/bin/sh
set -eu
base=$PWD
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cd "$tmp"; mkdir -p internal/bin internal/rules runtime runtime/lock
echo tproxy >runtime/mode; echo stamp > internal/rules/stamp
for f in 4 6; do echo sample > "internal/rules/ipv$f-cn-ip"; done
sed -e "s|D=/data/adb/concord-root|D=$tmp|" -e 's@/proc/$$/cgroup@mock.group@g;s@/sys/fs/cgroup/cgroup.procs@mock.procs@g' -e '/^app_catalog() {/a\
  echo "org.test 10001 user"; return 0' "$base/module/ctl.sh" >ctl.sh
for kind in cn-info list-apps; do
  sh ./ctl.sh "$kind" >out 2>err || { cat err; exit 1; }; test ! -s err
  case $kind in cn-info) grep -qx stamp out;; list-apps) grep -qx "org.test 10001 user" out;; esac
done
echo 0::/apps/uid_10423/pid_123 >runtime/mock.group
if sh ./ctl.sh core-exec; then exit 1; fi
grep -q "cannot leave" runtime/boot.log; grep -Eq "^[0-9]+$" runtime/mock.procs
echo 0::/ >runtime/mock.group; : >runtime/mock.procs
cp /bin/true internal/bin/concord; sh ./ctl.sh core-exec; test ! -s runtime/mock.procs
echo "PASS: read-only dispatch, busy lock, cgroup rejection and boot path"
