#!/bin/sh
# Offline lifecycle: no real devices, processes, networking or timers.
set -eu
. ./concord/scripts/service.sh
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
M=$tmp; ROOT=$tmp; L=$tmp; mode=tproxy
alive() { return 1; }
dns_drop() { :; }; cleanup() { :; }
recovery_clock() { clock=$now; boot_id=$boot; }
start() { echo start >> calls; [ ! -e conflict ]; }
now=100; boot=one
online() { echo 123 >pid; echo "$1" >service.id; echo "$mode" >running; }
crash() { online "$1"; reap_core 123 core-exited "$1"; }
crash a
grep -q "^a 3 " recovery.pending
recover_core a; recover_core a
grep -q 恢复成功 recovery.last
now=150; online b
reap_core 123 tun-missing b
grep -q "^b 15 " recovery.pending
recover_core b
now=160; crash c; recover_core c
test ! -e recovery.pending; grep -q 已停止重试 recovery.last
test "$(wc -l <calls)" -eq 2
now=401; crash d
grep -q "^d 15 " recovery.pending
finish; recover_core d # manual stop during backoff
test "$(wc -l <calls)" -eq 2
boot=two; now=40; crash e; grep -q "^e 3 " recovery.pending
online f; reap_core 123 core-exited e; recover_core e
test "$(cat service.id)" = f; test -s running; finish
for flag in paused recovery-off disable remove update .reset-request; do
  touch "$flag"; crash g; test ! -e recovery.pending; rm -f "$flag"
  crash h; touch "$flag"; recover_core h; rm -f "$flag"
  test ! -e recovery.pending
done
test "$(wc -l <calls)" -eq 2
touch conflict; crash j; recover_core j; grep -q 恢复失败 recovery.last
echo "PASS: watcher generation, rolling rate limit, stop, pause, update, recovery failure"
