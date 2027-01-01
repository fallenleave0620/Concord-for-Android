#!/bin/sh
# Fake device and local shell fixtures only.
set -eu
base=$PWD
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cd "$tmp"; mkdir -p internal/bin runtime internal/dashboard
cp -R "$base/concord/scripts" internal/
sed "s|D=/data/adb/concord-root|D=$tmp|" "$base/module/ctl.sh" >ctl.sh
ctl(){ sh ./ctl.sh "$@"; }
printf "%048d\n" 0 >runtime/secret
echo tun >runtime/mode
cat >internal/bin/subctl <<'EOF'
#!/bin/sh
case $1 in
  core-check) echo '{"tag":"android-arm64-v1.2.3","sha256":"abc","size":42}';;
  core-fetch) [ ! -e reject ] && cp ../fixture "$4";;
  render) echo "dns: {}";;
  state-export|stage-ui) :;;
  *) exit 2;;
esac
EOF
cat >fixture <<'EOF'
#!/bin/sh
echo "$0" >>trace
[ "$1" != -t ] || { enabled=false; [ "$(cat mode)" != tun ] || enabled=true; grep -q "enable: $enabled" "$3" && [ ! -e invalid ]; }
EOF
chmod +x internal/bin/subctl
printf "#!/bin/sh\necho bundled >>trace\n" > internal/bin/concord
chmod +x internal/bin/concord
cat >> internal/scripts/service.sh <<'EOF'
service_exec(){ shift; exec "$@"; }
EOF
test "$(ctl core-status)" = '{"installed":"","tun":false}'
bundled=$(sha256sum internal/bin/concord | cut -d" " -f1)
test "$(ctl core-check)" = '{"installed":"","tun":false,"bundled":"'"$bundled"'","tag":"android-arm64-v1.2.3","sha256":"abc","size":42}'
if ctl core-install android-arm64-v1.2.3 "$bundled" 2>&1 | grep -q "与内置核心相同"; then :; else exit 1; fi
install(){ ctl core-install "android-arm64-v1.2.$1" abc; }
if install 3; then exit 1; fi
test ! -e cores/active; test ! -e runtime/trace
echo "# CONCORD_ROOT_TUN" >>fixture
install 3; ctl core-exec; tail -1 runtime/trace | grep -q /cores/a
ctl core-status | grep -q '"tun":true'
for mode in tproxy redir mixed; do
  echo "$mode" >runtime/mode; ctl core-exec; tail -1 runtime/trace | grep -q /cores/a
done
for flag in reject invalid paused running pid; do
  touch runtime/$flag
  if install 4; then exit 1; fi
  rm runtime/$flag; ctl core-status | grep -q v1.2.3
done
echo tun >runtime/mode
install 4; ctl core-exec; tail -1 runtime/trace | grep -q /cores/b
cat >> internal/scripts/service.sh <<'EOF'
alive(){ [ -e pid ]; }; ready(){ [ "$core_slot" = a ]; }
dns_drop(){ :; }; cleanup(){ :; }; stage_rules(){ :; }; setup_net(){ :; }; dns_install(){ :; }
launch(){ :; }; sleep(){ :; }; finish(){ rm -f pid running; }
kill(){ [ "$core_slot" = a ]; }
EOF
ctl start >result; grep -q 已回退 result
ctl core-status | grep -q v1.2.3
test "$(wc -l <cores/active)" = 1
ctl core-exec; tail -1 runtime/trace | grep -q /cores/a
if ctl core-reset; then exit 1; fi
rm runtime/pid runtime/running; ctl core-reset
install 5; ctl start
test "$(cat cores/active)" = "a android-arm64-v1.2.5 tun"
ctl core-exec; tail -1 runtime/trace | grep -q /cores/a
rm runtime/pid runtime/running; ctl core-reset
test ! -e cores/active; test ! -e cores/a; test ! -e cores/b
ctl core-exec; tail -1 runtime/trace | grep -qx bundled
echo "PASS: core check, TUN preflight and selection, install, lockout, preflight, startup rollback, reset"
