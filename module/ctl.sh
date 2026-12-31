#!/system/bin/sh
umask 077
M=$(cd "${0%/*}" && pwd) || exit 1
D=/data/adb/concord-root
B=$M/concord
T=ccord0
TABLE=20883
PREF=8843
CHAIN=CCORD_REDIRECT
ROOT=$D
R=$ROOT/runtime
H=$ROOT/cache
mkdir -p "$R" "$H/providers" || exit 1
D=$R
cd "$D" || exit 1
if [ ! -s mode ]; then "$M/subctl" state-export "$ROOT" "$R" || exit 1; fi
read -r mode < mode || exit 1
fail() { echo "Concord: $*" >&2; exit 1; }
alive() {
  [ -s pid ] && read -r pid < pid && [ "$(readlink /proc/$pid/exe)" = "$(readlink -f "$B")" ]
}
valid() { case "$1" in tun|tproxy|redir|mixed) return 0;; *) fail "mode: tun | tproxy | redir | mixed";; esac; }
render() {
  valid "$1"
  read -r token < secret || return 1
  [ "${#token}" = 48 ] || return 1
  case $token in *[!0-9a-f]*) return 1;; esac
  src=profile.yaml
  if [ -f subs.json ] || [ "${2:-}" = next ]; then
    which_db=
    [ "${2:-}" != next ] || which_db=next
    "$M/subctl" render $which_db >sub.body || return 1
    if [ -s sub.body ]; then src=sub.body; fi
  fi
  # Only migrate an untouched stock profile after a successful startup.
  if [ "$src" = profile.yaml ] && [ -f "$M/cn/cc-cn.txt" ] && command -v sha256sum >/dev/null; then
    oldsum=$(sha256sum profile.yaml) || return 1
    if [ "${oldsum%% *}" = d1b7ac7d51ad3394b7e7986bcd7de42deeb1af42500b496225154e58e9e6ec55 ]; then
      src=$M/config.yaml
    fi
  fi
  if grep -Eq "^(port|mixed-port|redir-port|socks-port|tproxy-port|allow-lan|bind-address|external-controller[^:]*|external-ui[^:]*|secret|tun|listeners)[[:space:]]*:|^---|^\.\.\." "$src"; then
    echo "Remove module-owned fields from config.yaml profile" >&2; return 1
  fi
  enabled=false; redir=0
  [ "$1" != tun ] || enabled=true
  [ "$1" != redir ] || redir=7892
  dest=candidate.yaml
  [ -z "${2:-}" ] || dest=sub.check.yaml
  cat > "$dest" <<EOF
mixed-port: 7890
redir-port: $redir
allow-lan: false
bind-address: 127.0.0.1
external-controller: 127.0.0.1:9090
external-ui: ui-official
secret: "$token"
external-controller-cors:
  allow-origins: ["http://127.0.0.1:9090"]
tun:
  enable: $enabled
  device: ccord0
  mtu: 1500
  auto-route: false
  auto-detect-interface: false
  dns-hijack: ["any:53"]
EOF
  if [ "$1" = tproxy ]; then
    cat >> "$dest" <<EOF
listeners:
  - {name: tp4, type: tproxy, listen: "127.0.0.1", port: "7893", udp: true}
  - {name: tp6, type: tproxy, listen: "::1", port: "7894", udp: true}
EOF
  fi
  cat "$src" >> "$dest" && "$B" -t -c "$D/$dest"
}
ipt() { /system/bin/iptables -w 3 -t nat "$@"; }
# Primary user only. Resolve package names at each start, never persist UID identity.
kawk() {
  if command -v awk >/dev/null; then awk "$@"; return; fi
  for bb in /data/adb/ksu/bin/busybox /data/adb/magisk/busybox; do
    if [ -x "$bb" ]; then "$bb" awk "$@"; return; fi
  done
  return 1
}
packages() {
  raw=$(cmd package list packages -U --user 0) || return 1
  printf '%s\n' "$raw" | kawk '
    /^package:[a-zA-Z0-9_.]+ uid:[0-9]+/ {
      split($1,p,":"); split($2,u,":"); if (u[2]>=10000 && u[2]<=99999) { print p[2],u[2]; n++ }
    } END { if (!n) exit 1 }'
}
# Display system UIDs too, but never include them in packages() for routing.
app_catalog() {
  system=$(cmd package list packages -U -s --user 0) || return 1
  user=$(cmd package list packages -U -3 --user 0) || return 1
  { printf "%s\n" "$system"; echo --; printf "%s\n" "$user"; } | kawk '
    BEGIN { type="system" }
    $0=="--" { type="user"; next }
    /^package:[a-zA-Z0-9_.]+ uid:[0-9]+/ {
      split($1,p,":"); split($2,u,":")
      if (u[2] <= 99999 && !seen[p[2]]++) { print p[2],u[2],type; n++ }
    } END { if (!n) exit 1 }'
}
policy() { if [ -f apps ]; then cat apps; else echo all; fi; }
ranges() {
  kind=$(head -n 1 "$1") || return 1
  case $kind in all) echo 10000-99999; return;; allow|deny) :;; *) return 1;; esac
  catalog=$(packages) || return 1
  printf '%s\n' "$catalog" | kawk -v kind="$kind" '
    NR==FNR { if (FNR>1) wanted[$1]=1; next }
    ($1 in wanted) { picked[$2]=1; found=1 }
    END {
      if (kind=="allow" && !found) exit 1
      first=0
      for (i=10000;i<=100000;i++) {
        take=(i<100000 && ((i in picked)==(kind=="allow")))
        if (take && !first) first=i
        if (!take && first) { print first "-" (i-1); first=0 }
      }
    }' "$1" -
}
rule() {
  if [ "$2" = add ]; then
    while read -r range; do
      echo "$range" >> "own$1" || return 1
      ip "-$1" rule add pref "$PREF" uidrange "$range" lookup "$TABLE" || return 1
    done < uid.ranges
  else
    if [ ! -s "own$1" ]; then ip "-$1" rule del pref "$PREF" uidrange 10000-99999 lookup "$TABLE"; return; fi
    while read -r range; do
      ip "-$1" rule del pref "$PREF" uidrange "$range" lookup "$TABLE" || :
    done < "own$1"
  fi
}
# Reject gaps inside the module chain, retaining the original single OUTPUT jump.
filter_apps() {
  nextuid=10000
  while IFS=- read -r lo hi; do
    if [ "$lo" -gt "$nextuid" ]; then
      "$1" -A "$2" -m owner --uid-owner "$nextuid-$((lo-1))" -j RETURN || return 1
    fi
    nextuid=$((hi+1))
  done < uid.ranges
  if [ "$nextuid" -le 99999 ]; then
    "$1" -A "$2" -m owner --uid-owner "$nextuid-99999" -j RETURN || return 1
  fi
}
# Set only one mark bit so netd retains the network ID and permission bits.
TPMARK=0x40000000/0x40000000
# One atomic pointer selects both families; use bundled lists until a successful update.
cn_read() {
  cnflags=00; cndir=$M/cn
  if [ -f cn.state ]; then
    read -r cnflags slot <cn.state || return 1
    case $slot in a|b) cndir=cn.$slot;; builtin) :;; *) return 1;; esac
  else slot=builtin; fi
  case $cnflags in 00|01|10|11) :;; *) return 1;; esac
}
cn_validate() {
  kawk -v f="$1" -F/ '
    NF!=2 || $2 !~ /^[0-9]+$/ || seen[$0]++ || NR>20000 {exit 1}
    f==4 {
      if ($2<8 || $2>32 || split($1,a,"[.]")!=4) exit 1
      for(i=1;i<=4;i++) if(a[i]!~/^[0-9]+$/ || length(a[i])>3 || a[i]+0>255) exit 1
    }
    f==6 {
      if ($2<16 || $2>128 || $1 !~ /^2[0-9a-fA-F]+:/ || $1~/[^0-9a-fA-F:]|:::|::.*::/ || $1~/[^:]:$/) exit 1
      n=split($1,a,":"); compact=index($1,"::"); k=0
      for(i=1;i<=n;i++) if(length(a[i])>4) exit 1; else if(length(a[i])) k++
      if(length(a[1])!=4 || (compact ? k>=8 : k!=8)) exit 1
    }
    END {if (NR < (f==4 ? 1000 : 300)) exit 1}
  ' "$2"
}
cn_restore() { "${tx}-restore" -w 3 -n < "$1"; }
cn_apply() {
  cn_read || return 1
  case "$tf:$cnflags" in 4:1?|6:?1) :;; *) return 0;; esac
  list="$cndir/ipv$tf-cn-ip"
  cn_validate "$tf" "$list" || return 1
  # goto (not jump): a bucket RETURN exits CCORD_OUT; misses still need the mark.
  kawk -v f="$tf" -v mark="$TPMARK" -v undo="cn$tf.next" '
    {split($0,a,f==4?"[.]":":"); b=tolower(a[1]); buckets[b]=1; rows[b]=rows[b] "-A CCN_" b " -d " $0 " -j RETURN\n"}
    END {
      print "*mangle"; print "*mangle" >undo
      for (b in buckets) {print "-N CCN_" b; print "-F CCN_" b >undo; print "-X CCN_" b >undo}
      for (b in buckets) {
        printf "%s",rows[b]
        print "-A CCN_" b " -p tcp -j MARK --set-xmark " mark
        print "-A CCN_" b " -p udp -j MARK --set-xmark " mark
        print "-A CCORD_OUT -d " b (f==4?".0.0.0/8":"::/16") " -g CCN_" b
      }
      print "COMMIT";print "COMMIT" >undo
    }' "$list" >cn.batch || return 1
  [ ! -f "cn$tf.undo" ] || return 1
  cn_restore cn.batch || return 1
  mv "cn$tf.next" "cn$tf.undo"
}
cn_fetch() {
  command -v curl >/dev/null || { echo "需要支持 HTTPS 的 curl，仍可用内置规则" >&2; return 1; }
  curl -q -fsS --proto =https --max-time 22 --max-filesize 1048576 -o "$2" "https://raw.githubusercontent.com/gaoyifan/china-operator-ip/ip-lists/$1"
}
cn_update() {
  if [ "$slot" = a ]; then next=b; else next=a; fi
  mkdir -p "cn.$next" || return 1
  for fam in 4 6; do
    file="cn.$next/ipv$fam-cn-ip"; src=china.txt; [ "$fam" != 6 ] || src=china6.txt
    cn_fetch "$src" "$file" && cn_validate "$fam" "$file" || return 1
    awk_count=$(kawk 'END {print NR}' "$file") || return 1
    prior=$(kawk 'END {print NR}' "$cndir/ipv$fam-cn-ip") || return 1
    [ "$((awk_count*4))" -ge "$((prior*3))" ] || return 1
  done
  date -u +%Y-%m-%dT%H:%MZ > "cn.$next/stamp" || return 1
  slot=$next
}
cn_change() {
  [ "$mode" = tproxy ] || fail "仅 TProxy 支持"
  cn_read || fail cn.state
  old="$cnflags $slot"
  case "$1" in
    cn-update) cn_update || fail "更新失败，旧规则保留";;
    cn-set) case "$2" in 00|01|10|11) cnflags=$2;; *) fail flags;; esac;;
  esac
  echo "$cnflags $slot" > cn.tmp && mv cn.tmp cn.state || fail write
  if alive; then
    finish
    if ! (start); then
      echo "$old" >cn.tmp && mv cn.tmp cn.state || fail rollback
      (start) || fail "已还原配置，服务恢复失败，请查看日志"
      fail "加载失败，已恢复旧设置"
    fi
  fi
}

tp_family() {
  tf=$1; tx=/system/bin/iptables; tip=127.0.0.1; tn=$lan; tp=7893; td=0.0.0.0/0
  if [ "$tf" = 6 ]; then
    tx=/system/bin/ip6tables; tip=::1; tn="::/128 $lan6"; tp=7894; td=::/0
  fi
  to=CCORD_OUT; ti=CCORD_IN
}
tm() { "$tx" -w 3 -t mangle "$@"; }
trule() { ip "-$tf" rule "$1" pref 8844 fwmark "$TPMARK" lookup 20884; }
troute() { ip "-$tf" route "$1" local "$td" dev lo table 20884; }
tout() { tm "$1" OUTPUT -m owner --uid-owner 10000-99999 -j "$to"; }
tin() { tm "$1" PREROUTING -i lo -m mark --mark "$TPMARK" -j "$ti"; }
tp_add() {
  tp_family "$1"
  rules=$(ip "-$tf" rule show) || return 1
  echo "$rules" | grep -q "^8844:" && return 1
  [ -z "$(ip "-$tf" route show table 20884 2>/dev/null)" ] || return 1
  tm -N "$to" || return 1
  : > "tp$tf.out" || { tm -X "$to"; return 1; }
  tm -N "$ti" || return 1
  : > "tp$tf.in" || { tm -X "$ti"; return 1; }
  filter_apps tm "$to" || return 1
  for dest in $tn; do tm -A "$to" -d "$dest" -j RETURN || return 1; done
  tm -A "$to" -m addrtype --dst-type LOCAL -j RETURN || return 1
  cn_apply || return 1
  for proto in tcp udp; do
    tm -A "$ti" -p "$proto" -j TPROXY --on-ip "$tip" --on-port "$tp" --tproxy-mark "$TPMARK" || return 1
    tm -A "$to" -p "$proto" -j MARK --set-xmark "$TPMARK" || return 1
  done
  troute add && : > "tp$tf.route" && trule add && : > "tp$tf.rule" &&
    tin -I && : > "tp$tf.pre" && tout -I
}
tp_del() {
  tp_family "$1"
  if [ -f "tp$tf.out" ]; then
    tout -D 2>/dev/null || :
    if ! tm -S "$to" >/dev/null 2>&1 || { tm -F "$to" && tm -X "$to"; }; then rm -f "tp$tf.out"; fi
  fi
  if [ -f "cn$tf.undo" ] && [ ! -f "tp$tf.out" ]; then
    cn_restore "cn$tf.undo" && rm -f "cn$tf.undo"
  fi
  if [ -f "tp$tf.rule" ]; then trule del 2>/dev/null || :; rm -f "tp$tf.rule"; fi
  if [ -f "tp$tf.route" ]; then troute del 2>/dev/null || :; rm -f "tp$tf.route"; fi
  if [ -f "tp$tf.pre" ]; then tin -D 2>/dev/null || :; rm -f "tp$tf.pre"; fi
  if [ -f "tp$tf.in" ]; then
    if ! tm -S "$ti" >/dev/null 2>&1 || { tm -F "$ti" && tm -X "$ti"; }; then rm -f "tp$tf.in"; fi
  fi
}
cleanup() {
  tp_del 4; tp_del 6
  for fam in 4 6; do
    [ -f own$fam ] || continue
    rule "$fam" del 2>/dev/null || :
    ip "-$fam" route del default dev "$T" table "$TABLE" 2>/dev/null || :
    if [ "$fam" = 4 ]; then nets=$lan; else nets=$lan6; fi
    for cidr in $nets; do ip "-$fam" route del throw "$cidr" table "$TABLE" 2>/dev/null || :; done
    rm -f own$fam
  done
  if [ -f ownredir ]; then
    ipt -D OUTPUT -p tcp -m owner --uid-owner 10000-99999 -j "$CHAIN" 2>/dev/null || :
    ipt -F "$CHAIN" && ipt -X "$CHAIN" && rm -f ownredir
  fi
}
route_app() {
  fam=$1; shift
  ip "-$fam" rule show | grep -q "^$PREF:" && return 1
  [ -z "$(ip "-$fam" route show table "$TABLE" 2>/dev/null)" ] || return 1
  : > own$fam || return 1
  for cidr do ip "-$fam" route add throw "$cidr" table "$TABLE" || return 1; done
  ip "-$fam" route add default dev "$T" table "$TABLE" && rule "$fam" add
}
lan="0.0.0.0/8 10.0.0.0/8 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.168.0.0/16 224.0.0.0/4 240.0.0.0/4"
lan6="::1/128 fe80::/10 fc00::/7 ff00::/8"
setup_net() {
  if [ "$mode" != mixed ]; then
    policy > apps.active && ranges apps.active > uid.ranges || return 1
  fi
  case $mode in
    tproxy) tp_add 4 && tp_add 6;;
    tun)
      ip link set dev "$T" mtu 1500 up &&
      ip -4 addr add 198.18.0.1/30 dev "$T" &&
      ip -6 addr add fdfe:dcba:9876::1/126 dev "$T" nodad &&
      route_app 4 $lan && route_app 6 $lan6;;
    redir)
      ipt -N "$CHAIN" || return 1
      : > ownredir
      filter_apps ipt "$CHAIN" || return 1
      for addr in $lan; do ipt -A "$CHAIN" -d "$addr" -j RETURN || return 1; done
      ipt -A "$CHAIN" -p tcp -j REDIRECT --to-ports 7892 &&
      ipt -I OUTPUT 1 -p tcp -m owner --uid-owner 10000-99999 -j "$CHAIN";;
    mixed) return 0;;
  esac
}
listening() {
  hex=$(printf "%04X" "$1")
  for sock in /proc/"$pid"/fd/*; do readlink "$sock"; done |
    sed -n "s/^socket:\[\([0-9]*\)\]$/\1/p" > sockets
  proto=${2:-tcp}; state=0A; [ "$proto" != udp ] || state=07
  kawk -v state="$state" -v p=":$hex" 'NR==FNR { a[$1]=1; next } $4==state && $2 ~ (p "$") && ($10 in a) {ok=1} END {exit !ok}' sockets /proc/net/$proto /proc/net/${proto}6
}
ready() {
  listening 9090 && listening 7890 || return 1
  case $mode in
    tun) [ -e /sys/class/net/ccord0 ];;
    tproxy) listening 7893 && listening 7893 udp && listening 7894 && listening 7894 udp;;
    redir) listening 7892;;
    mixed) return 0;;
  esac
}
finish() {
  cleanup
  if alive; then
    kill "$pid" 2>/dev/null
    n=0; while alive && [ "$n" -lt 8 ]; do sleep 1; n=$((n+1)); done
    if alive; then kill -9 "$pid" 2>/dev/null; fi
  fi
  rm -f pid sockets running
}
sub_change() {
  result=$("$M/subctl" "$1" "$2") || exit 1
  render "$mode" next >check.log 2>&1 || fail "订阅或 DNS 校验失败，未更改配置。请查看 check.log"
  if [ "$result" = restart ] && alive; then
    if [ -f subs.json ]; then cp subs.json subs.old || fail backup; else echo '{"Items":{}}' >subs.old || fail backup; fi
    mv -f subs.pending subs.json || fail save
    finish
    if ! (start); then
      mv -f subs.old subs.json || fail rollback
      (start) || fail "已还原配置，服务恢复失败，请查看日志"
      fail "启动失败，已恢复原订阅"
    fi
  else
    mv -f subs.pending subs.json || fail save
  fi
  echo OK
}
# A WebUI shell inherits Android’s app freezer group. Move only this new
# service child, before it spawns threads. Never move the manager or caller.
service_exec() {
  role=$1; shift
  group=$(sed -n "s/^0:://p" /proc/$$/cgroup)
  case "$group" in
    /apps/*|/uid_*/pid_*)
      if ! echo "$$" > /sys/fs/cgroup/cgroup.procs || ! grep -qx "0::/" /proc/$$/cgroup; then
        echo "$(date) $role: cannot leave manager cgroup; use boot service" >>boot.log
        exit 1
      fi;;
  esac
  echo "$(date) $role pid=$$ cgroup=${group:-unknown} -> $(sed -n "s/^0:://p" /proc/$$/cgroup)" >>boot.log
  exec "$@"
}
launch() {
  if command -v setsid >/dev/null 2>&1; then
    exec nohup setsid /system/bin/sh "$M/ctl.sh" "$@"
  else
    exec nohup /system/bin/sh "$M/ctl.sh" "$@"
  fi
}
start() {
  if alive; then echo "Already running ($pid)"; return 0; fi
  [ ! -e "$M/disable" ] && [ ! -e "$M/remove" ] || fail disabled
  if [ "$mode" != mixed ]; then
    for other in sing-box mihomo clash; do
      if pidof "$other" >/dev/null 2>&1; then fail "Stop $other first"; fi
    done
  fi
  cleanup
  if [ "$mode" = tun ] && [ -e /sys/class/net/ccord0 ]; then fail "ccord0 occupied"; fi
  # File providers are resolved below Concord home. Only copy validated data, not code.
  cn_read || fail cn.state
  mkdir -p "$H/providers" || fail providers
  for key in cc-cn cc-global cc-v4 cc-v6; do
    case $key in
      cc-v4) data=$cndir/ipv4-cn-ip;;
      cc-v6) data=$cndir/ipv6-cn-ip;;
      *) data=$M/cn/$key.txt;;
    esac
    dst=$H/providers/$key.txt
    [ -s "$data" ] && cp "$data" "$dst.new" && mv -f "$dst.new" "$dst" || fail "Rule data: $key"
  done
  mkdir -p "$H/ui-official" || fail ui
  cp -R "$M/ui/." "$H/ui-official/" || fail ui
  render "$mode" >check.log 2>&1 || fail "Check $D/check.log"
  export CONCORD_ROOT_TUN=1 HOME="$H" TMPDIR="$D"
  [ ! -f core.log ] || mv -f core.log core.previous.log
  launch core-exec </dev/null >core.log 2>&1 &
  pid=$!; echo "$pid" > pid
  n=0
  until alive && ready; do
    if ! kill -0 "$pid" 2>/dev/null || [ "$n" -ge 35 ]; then finish; fail "Startup failed: $D/core.log"; fi
    sleep 1; n=$((n+1))
  done
  if ! setup_net || ! alive; then finish; fail "Routing failed; stopped"; fi
  if [ "$src" = "$M/config.yaml" ] && [ "$(sha256sum profile.yaml)" = "${oldsum:-}" ]; then
    cp "$src" profile.new && mv -f profile.new profile.yaml || echo "Default migration deferred" >&2
  fi
  echo "$mode" > running
  launch watch-exec "$pid" </dev/null >>boot.log 2>&1 &
  watcher=$!; sleep 1
  if ! kill -0 "$watcher" 2>/dev/null || ! alive; then finish; fail "Monitor failed: $D/boot.log"; fi
  echo "Running $mode ($pid)"
}
# Same-ID, userspace-only upgrade. Leave promotion of modules_update and all
# manager flags to the root manager. Both versions must use the v0.5+ PID,
# lock and routing-state conventions.
hot_upgrade() {
  live=/data/adb/modules/concord_root
  live_id=$(stat -c %d:%i "$live") && stage_id=$(stat -c %d:%i "$M") || fail "Unknown install layout"
  [ "$M" = /data/adb/modules_update/concord_root ] &&
    [ "$(readlink -f "$live")" = "$live" ] &&
    [ "$(readlink -f "$M")" = "$M" ] &&
    [ "$stage_id" != "$live_id" ] || fail "Not an isolated update"
  for dir in "$M" "$live"; do
    [ -f "$dir/skip_mount" ] && [ ! -e "$dir/remove" ] && [ ! -e "$dir/disable" ] &&
      grep -qx id=concord_root "$dir/module.prop" || fail "Not an active userspace module"
  done
  oldcode=$(sed -n "s/^versionCode=//p" "$live/module.prop")
  newcode=$(sed -n "s/^versionCode=//p" "$M/module.prop")
  [ "$oldcode" -ge 800 ] && [ "$newcode" -ge "$oldcode" ] || fail "Incompatible version"
  hotfiles="concord subctl ui cn webroot config.yaml licenses Zashboard.source root-tun.patch README.md action.sh service.sh uninstall.sh ctl.sh module.prop"
  for item in $hotfiles; do
    [ -e "$live/$item" ] && [ ! -L "$live/$item" ] &&
      [ -e "$M/$item" ] && [ ! -L "$M/$item" ] || fail "Incompatible layout: $item"
  done
  for item in concord subctl ctl.sh; do [ -x "$M/$item" ] || fail "$item not executable"; done
  [ -s "$M/webroot/index.html" ] && [ -s "$M/ui/index.html" ] || fail "Missing UI"
  stage=$M; M=$live; B=$M/concord; was_online=0
  [ ! -L "$live/.concord-hot" ] || fail "Unsafe live directory"
  if alive; then was_online=1
  elif [ -e running ] || [ -e pid ]; then
    stale=$(cat pid 2>/dev/null)
    case $stale in ""|*[!0-9]*) fail "Ambiguous service state";; esac
    if [ -d "/proc/$stale" ] || [ -e "/sys/class/net/$T" ] || pidof concord >/dev/null 2>&1; then fail "Ambiguous service state"; fi
    echo "$(date) cleaning stale pid=$stale before upgrade" >>boot.log
    finish
  fi
  # Copy first: ENOSPC or a bad profile must not interrupt a working service.
  tmp=$live/.concord-hot
  mkdir "$tmp" || fail "Live directory unavailable or earlier recovery pending"
  resume_old=0; starting=0
  trap hot_rollback EXIT
  mkdir "$tmp/next" "$tmp/old" || exit 1
  for item in $hotfiles; do cp -Rp "$stage/$item" "$tmp/next/" || exit 1; done
  ( trap - EXIT; M=$tmp/next; B=$M/concord; render "$mode" hot ) >check.log 2>&1 || fail "New build failed preflight"
  if [ "$was_online" = 1 ]; then
    resume_old=1; finish
    kill -0 "$pid" 2>/dev/null && fail "Core still stopping"
  fi
  for item in $hotfiles; do
    mv "$live/$item" "$tmp/old/" && mv "$tmp/next/$item" "$live/" || exit 1
  done
  if [ "$was_online" = 1 ]; then
    starting=1
    (trap - EXIT; start) && alive || fail "New core failed to start"
  fi
  trap 'unlock "$operation"' EXIT
  rm -rf "$tmp"
  echo "Hot upgrade OK (previous running state preserved)"
}
hot_rollback() {
  trap - EXIT
  trap "" HUP INT TERM
  if [ "$starting" = 1 ]; then finish; fi
  bad=0
  for item in $hotfiles; do
    if [ -e "$tmp/old/$item" ]; then
      if [ -e "$live/$item" ]; then mv "$live/$item" "$tmp/next/" || { bad=1; continue; }; fi
      mv "$tmp/old/$item" "$live/" || bad=1
    fi
  done
  if [ "$bad" = 0 ]; then
    rm -rf "$tmp"
    if [ "${resume_old:-0}" = 1 ]; then (start) || echo "Recovery failed, see logs"; fi
  else echo "Recovery incomplete; reboot required"; fi
  unlock failed
  exit 1
}
case "$1" in
  key) cat secret; exit $?;;
  sub-list) exec "$M/subctl" list;;
  sub-dns) exec "$M/subctl" dns "$2";;
  cn-info)
    [ "$mode" = tproxy ] && cn_read || fail mode
    echo "$cnflags"
    for fam in 4 6; do kawk 'END {print NR}' "$cndir/ipv$fam-cn-ip" || fail list; done
    cat "$cndir/stamp" || fail stamp; exit 0;;
  list-apps) [ "$mode" != mixed ] || fail mixed; policy && echo -- && app_catalog || fail "无法读取应用列表"; exit 0;;
  core-exec) service_exec core "$B" run -d "$H" -c "$D/candidate.yaml";;
  watch-exec) service_exec watch /system/bin/sh "$M/ctl.sh" watch "$2";;
  watch)
    reason=core-exited; misses=0
    while alive && [ "$pid" = "$2" ]; do
      sleep 5
      [ ! -e "$M/disable" ] && [ ! -e "$M/remove" ] || { reason=disabled; break; }
      if [ "$mode" = tun ] && [ ! -e /sys/class/net/ccord0 ]; then
        misses=$((misses+1)); [ "$misses" -lt 3 ] || { reason=tun-missing; break; }
      else misses=0; fi
    done
    tries=0
    while [ "$(cat pid 2>/dev/null)" = "$2" ]; do
      /system/bin/sh "$M/ctl.sh" reap "$2" "$reason" && exit 0
      tries=$((tries+1)); [ "$tries" -lt 100 ] || fail "reap timeout $2"
      sleep 1
    done
    exit 0;;
  status)
    if alive && [ -s running ]; then echo "Online · $(cat running) · PID $pid"; else echo "Offline · $mode"; fi; exit 0;;
  panel)
    alive || fail "Offline: see $D/boot.log and $D/core.log"
    am start -a android.intent.action.VIEW -d http://127.0.0.1:9090/ui/ >/dev/null
    echo "127.0.0.1:9090/ui/ · secret: $D/secret"; exit $?;;
esac
if ! mkdir lock 2>/dev/null; then
  owner=$(cat lock/pid 2>/dev/null)
  if [ -n "$owner" ] && ! kill -0 "$owner" 2>/dev/null; then
    rm -f lock/pid; rmdir lock && mkdir lock || fail busy
  else fail busy; fi
fi
echo $$ > lock/pid
unlock() {
  result=$?
  [ "${1:-}" != failed ] || result=1
  if [ "$result" = 0 ]; then
    case "${1:-}" in mode|apps|sub-save|sub-update|sub-select|sub-delete|cn-update|cn-set)
      "$M/subctl" state-save "$ROOT" "$R" || { echo "YAML save failed" >&2; result=1; };;
    esac
  fi
  rm -f sub.body sub.check.yaml subs.next subs.pending subs.old lock/pid; rmdir lock
  trap - EXIT
  exit "$result"
}
operation=$1
trap 'unlock "$operation"' EXIT
trap 'exit 1' HUP INT TERM
case "$1" in start|restart|mode|apps|sub-save|sub-update|sub-select|sub-delete|cn-update|cn-set|check)
  "$M/subctl" state-export "$ROOT" "$R" || exit 1
  read -r mode < mode || exit 1;;
esac
case "$1" in
  hot-upgrade) hot_upgrade;;
  sub-save|sub-update|sub-select|sub-delete) sub_change "${1#sub-}" "$2";;
  cn-update|cn-set) cn_change "$@";;
  apps)
    [ "$mode" != mixed ] && [ "$2" = "$mode" ] || fail "模式已更改，请刷新"
    case "$3" in all|allow|deny) :;; *) fail policy;; esac
    kind=$3; shift 3
    for pkg do case "$pkg" in ""|*[!a-zA-Z0-9_.]*) fail package;; esac; done
    { echo "$kind"; for pkg do echo "$pkg"; done; } > apps.next || fail write
    ranges apps.next > ranges.next || fail "应用列表不可用或白名单无有效应用"
    policy > apps.old || fail backup
    mv -f apps.next apps || fail save
    if alive; then
      finish
      if ! (start); then
        mv -f apps.old apps || fail rollback
        (start) || fail "未能恢复服务，请检查日志"
        fail "应用失败，已恢复原名单"
      fi
    fi
    rm -f apps.old ranges.next
    echo "已保存应用策略";;
  start) start;;
  stop) finish; echo Stopped;;
  reap) if [ "$(cat pid 2>/dev/null)" = "$2" ]; then echo "$(date) reap pid=$2 reason=$3" >>boot.log; finish; fi;;
  check) render "$mode";;
  restart|mode)
    new=$mode
    if [ "$1" = mode ]; then new=$2; valid "$new"; fi
    render "$new" >check.log 2>&1 || fail "Invalid config; previous service kept"
    prev=$mode; was=0; if alive; then was=1; fi
    finish
    echo "$new" > mode || fail mode
    if (mode=$new; start); then exit 0; fi
    echo "$prev" > mode
    if [ "$was" = 1 ] && [ "$new" != "$prev" ]; then
      (mode=$prev; start) || fail "Recovery failed; see logs"
    fi
    fail "Failed to start $new; restored mode $prev";;
  *) fail "start | stop | restart | status | check | panel | mode tun|tproxy|redir|mixed";;
esac
