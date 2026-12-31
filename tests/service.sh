#!/bin/sh
set -eu
base=$PWD
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cd "$tmp"; mkdir -p internal/bin internal/rules runtime runtime/lock
echo tproxy >runtime/mode; echo stamp > internal/rules/stamp
for f in 4 6; do echo sample > "internal/rules/ipv$f-cn-ip"; done
mkdir -p internal/scripts
for src in "$base"/concord/scripts/*.sh; do
  sed -e 's@/proc/[$][$]/cgroup@mock.group@g;s@/sys/fs/cgroup/cgroup.procs@mock.procs@g' "$src" >"internal/scripts/${src##*/}"
done
sed -e "s|D=/data/adb/concord-root|D=$tmp|" -e '/^case "$1" in$/i app_catalog(){ echo "org.test 10001 user"; }' "$base/module/ctl.sh" >ctl.sh
for kind in cn-info list-apps; do
  sh ./ctl.sh "$kind" >out 2>err || { cat err; exit 1; }; test ! -s err
  case $kind in cn-info) grep -qx stamp out;; list-apps) grep -qx "org.test 10001 user" out;; esac
done
echo 0::/apps/uid_10423/pid_123 >runtime/mock.group
if sh ./ctl.sh core-exec; then exit 1; fi
grep -q "cannot leave" logs/boot.log; grep -Eq "^[0-9]+$" runtime/mock.procs
echo 0::/ >runtime/mock.group; : >runtime/mock.procs
cp /bin/true internal/bin/concord; sh ./ctl.sh core-exec; test ! -s runtime/mock.procs
echo "PASS: read-only dispatch, busy lock, cgroup rejection and boot path"

rmdir runtime/lock
cat >>internal/scripts/service.sh <<'EOF'
alive() { pid=123; [ -s running ]; }
ready() { return 0; }
ipt() { echo "$*" >>trace; }
ip() { exit 90; }
tm() { exit 91; }
kill() { rm -f running; }
EOF
if sh ./ctl.sh pause; then exit 2; fi
echo mixed >runtime/running
for op in pause resume; do if sh ./ctl.sh "$op"; then exit 3; fi; done
echo redir >runtime/running; : >runtime/ownredir
printf "%s\n" '#!/bin/sh' '[ "$1" = runtime-config ] && echo "mixed-port: 7890"' >internal/bin/subctl
chmod +x internal/bin/subctl
echo deny >runtime/apps.active
sh ./ctl.sh runtime-config | grep -qx "online redir 123 deny none"
if sh ./ctl.sh runtime-config /dev/null; then exit 5; fi
test "$(sh ./ctl.sh status)" = "Online · redir · PID 123"
sh ./ctl.sh pause
sh ./ctl.sh runtime-config | grep -qx "paused redir 123 deny none"
test "$(sh ./ctl.sh status)" = "Online · redir · PID 123 · Paused"
for op in restart mode apps cn-update cn-set sub-save sub-update sub-select sub-delete hot-upgrade; do
  if sh ./ctl.sh "$op" 2>err; then exit 4; fi
  grep -q "已暂停接管" err
done
sh ./ctl.sh resume
test "$(sh ./ctl.sh status)" = "Online · redir · PID 123"
sh ./ctl.sh pause; sh ./ctl.sh stop
sh ./ctl.sh log boot >history
grep -q "已暂停自动接管" history; grep -q "已恢复自动接管" history
grep -q "已执行停止服务" history
if sh ./ctl.sh log boot extra; then exit 1; fi
test ! -e runtime/paused; test ! -e runtime/ownredir
test "$(sh ./ctl.sh status)" = "Offline · tproxy"
echo "PASS: pause status, mixed/offline rejection, settings guard and stop cleanup"
