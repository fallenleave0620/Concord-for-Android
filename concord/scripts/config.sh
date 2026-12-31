valid() { case "$1" in tun|tproxy|redir|mixed) return 0;; *) fail "mode: tun | tproxy | redir | mixed";; esac; }
render() {
  valid "$1"
  read -r token < secret || return 1
  [ "${#token}" = 48 ] || return 1
  case $token in *[!0-9a-f]*) return 1;; esac
  src=profile.yaml
  which_db=
  [ "${2:-}" != next ] || which_db=next
  CONCORD_MODE="$1" "$M/internal/bin/subctl" render $which_db >sub.body || return 1
  if [ -s sub.body ]; then src=sub.body; fi
  if grep -Eq "^(port|mixed-port|redir-port|socks-port|tproxy-port|allow-lan|bind-address|external-controller[^:]*|external-ui[^:]*|secret|tun|listeners)[[:space:]]*:|^---|^\.\.\." "$src"; then
    echo "Remove module-owned fields from config.yaml" >&2; return 1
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
EOF
    if ipv6_enabled; then
      echo '  - {name: tp6, type: tproxy, listen: "::1", port: "7894", udp: true}' >> "$dest" || return 1
    fi
  fi
  cat "$src" >> "$dest" || return 1
  if "$B" -t -c "$D/$dest"; then
    echo "concord-check: ok" >&2
  else
    echo "concord-check: failed" >&2
    return 1
  fi
}

sub_change() {
  result=$("$M/internal/bin/subctl" "$1" "$2") || exit 1
  render "$mode" next >"$L/check.log" 2>&1 || fail "订阅或 DNS 校验失败，未更改配置。请查看 $L/check.log"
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
