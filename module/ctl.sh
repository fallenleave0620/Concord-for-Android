#!/system/bin/sh
umask 077
M=$(cd "${0%/*}" && pwd) || exit 1
D=/data/adb/concord-root
H=$D/home
B=$M/concord
T=ccord0
TABLE=20883
PREF=8843
CHAIN=CCORD_REDIRECT
cd "$D" || exit 1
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
  if grep -Eq "^(port|mixed-port|redir-port|socks-port|tproxy-port|allow-lan|bind-address|external-controller[^:]*|external-ui[^:]*|secret|tun|listeners)[[:space:]]*:|^---|^\.\.\." profile.yaml; then
    echo "Remove module-owned fields from profile.yaml" >&2; return 1
  fi
  enabled=false; redir=0
  [ "$1" != tun ] || enabled=true
  [ "$1" != redir ] || redir=7892
  cat > candidate.yaml <<EOF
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
    cat >> candidate.yaml <<EOF
listeners:
  - {name: tp4, type: tproxy, listen: "127.0.0.1", port: "7893", udp: true}
  - {name: tp6, type: tproxy, listen: "::1", port: "7894", udp: true}
EOF
  fi
  cat profile.yaml >> candidate.yaml && "$B" -t -c "$D/candidate.yaml"
}
ipt() { /system/bin/iptables -w 3 -t nat "$@"; }
rule() { ip "-$1" rule "$2" pref "$PREF" uidrange 10000-99999 lookup "$TABLE"; }
# Set only one mark bit so netd retains the network ID and permission bits.
TPMARK=0x40000000/0x40000000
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
  for dest in $tn; do tm -A "$to" -d "$dest" -j RETURN || return 1; done
  tm -A "$to" -m addrtype --dst-type LOCAL -j RETURN || return 1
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
  awk -v state="$state" -v p=":$hex" 'NR==FNR { a[$1]=1; next } $4==state && $2 ~ (p "$") && ($10 in a) {ok=1} END {exit !ok}' sockets /proc/net/$proto /proc/net/${proto}6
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
  mkdir -p "$H/ui-official" || fail ui
  cp -R "$M/ui/." "$H/ui-official/" || fail ui
  render "$mode" >check.log 2>&1 || fail "Check $D/check.log"
  export CONCORD_ROOT_TUN=1 HOME="$H" TMPDIR="$D"
  [ ! -f core.log ] || mv -f core.log core.previous.log
  nohup "$B" run -d "$H" -c "$D/candidate.yaml" </dev/null >core.log 2>&1 &
  pid=$!; echo "$pid" > pid
  n=0
  until alive && ready; do
    if ! kill -0 "$pid" 2>/dev/null || [ "$n" -ge 35 ]; then finish; fail "Startup failed: $D/core.log"; fi
    sleep 1; n=$((n+1))
  done
  if ! setup_net || ! alive; then finish; fail "Routing failed; stopped"; fi
  echo "$mode" > running
  nohup /system/bin/sh "$M/ctl.sh" watch "$pid" </dev/null >>boot.log 2>&1 &
  echo "Running $mode ($pid)"
}
case "$1" in
  watch)
    while alive && [ "$pid" = "$2" ]; do
      sleep 5
      [ ! -e "$M/disable" ] && [ ! -e "$M/remove" ] || break
      if [ "$mode" = tun ] && [ ! -e /sys/class/net/ccord0 ]; then break; fi
    done
    exec /system/bin/sh "$M/ctl.sh" reap "$2";;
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
trap 'rm -f lock/pid; rmdir lock' EXIT
trap 'exit 1' HUP INT TERM
case "$1" in
  start) start;;
  stop) finish; echo Stopped;;
  reap) if [ "$(cat pid 2>/dev/null)" = "$2" ]; then finish; fi;;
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
