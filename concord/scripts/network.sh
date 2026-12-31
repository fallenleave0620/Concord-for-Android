T=ccord0
TABLE=20883
PREF=8843
CHAIN=CCORD_REDIRECT
# Set only one mark bit so netd retains the network ID and permission bits.
TPMARK=0x40000000/0x40000000
ipt() { /system/bin/iptables -w 3 -t nat "$@"; }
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
# Suspend only the app entry points. Keep TUN addresses, policy tables,
# CN chains and local listeners intact until the normal stop path.
redir_hook() {
  ipt "$1" OUTPUT -p tcp -m owner --uid-owner 10000-99999 -j "$CHAIN"
}
app_hook() {
  case "$mode" in
    tun) ip "-$2" rule "$1" pref "$PREF" uidrange "$3" lookup "$TABLE";;
    tproxy) tp_family "$2"; tout "$1";;
    redir) redir_hook "$1";;
  esac
}
change_hook() {
  app_hook "$hook_action" "$1" "${2:-}" || return 1
  changed_hooks="$1:${2:-} $changed_hooks"
}
switch_hooks() {
  case "$mode" in
    tun)
      [ -f own4 ] && [ -f own6 ] || return 1
      for fam in 4 6; do
        while read -r range; do
          change_hook "$fam" "$range" || return 1
        done < "own$fam" || return 1
      done;;
    tproxy)
      [ -f tp4.out ] && [ -f tp6.out ] && change_hook 4 && change_hook 6;;
    redir) [ -f ownredir ] && change_hook 4;;
  esac
}
restore_hooks() {
  for entry in $changed_hooks; do
    app_hook "$hook_undo" "${entry%:*}" "${entry#*:}" || return 1
  done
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
    redir_hook -D 2>/dev/null || :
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
      redir_hook -I;;
    mixed) return 0;;
  esac
}
