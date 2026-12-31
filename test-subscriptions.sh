#!/bin/sh
set -eu
base=$PWD
d=$(mktemp -d);trap 'rm -rf "$d"' EXIT
mkdir -p "$d/internal/bin"
(cd subscriptions && go build -o "$d/internal/bin/subctl" .)
cd "$d";M=$d;D=$d;B=true;mode=tun
cp "$base/module/config.yaml" profile.yaml
printf "%048d\n" 0 > secret
sed -n '/^valid()/,/^start() {/p' "$base/module/ctl.sh" | sed '$d' > funcs
. ./funcs
fail(){ exit 1; }
alive(){ return 1; }
printf '%s\n' '#!/bin/sh' 'read -r arg; test "$arg" = "url = \"https://example.invalid/abc\"" || exit 1' 'cat input' >curl
chmod +x curl; export PATH="$d:$PATH"
change(){ sub_change "$1" "$(printf %s "$2" | base64 | tr -d "\n")"; }
printf "%s\n" "proxies: [{name: HK01, type: socks5, server: hk.example, port: 443}]" "rules: [MATCH]" "dns: {nameserver: [10.0.0.1]}" >input
change save '{"Name":"A","URL":"https://example.invalid/abc"}'
id=$(jq -r ".Items|keys[0]" subs.json)
req=$(printf '{"ID":"%s"}' "$id")
change select "$req";render tun;grep -q 10.0.0.1 candidate.yaml
grep -q GEOIP,CN,DIRECT candidate.yaml
render tproxy; grep -q RULE-SET,cc-v4 candidate.yaml; grep -q RULE-SET,cc-v6 candidate.yaml
! grep -q GEOIP candidate.yaml || exit 6
render tun; grep -q GEOSITE,cn,DIRECT candidate.yaml
! grep -q cc-v candidate.yaml || exit 7
change save "$(printf '{"ID":"%s","Name":"A","Override":true,"Servers":"8.8.8.8"}' "$id")"
sed -i s/10.0.0.1/10.0.0.2/ input
change update "$req";render tun;grep -q 8.8.8.8 candidate.yaml
change save "$(printf '{"ID":"%s","Name":"A"}' "$id")";render tun;grep -q 10.0.0.2 candidate.yaml
cp subs.json before;echo broken >input
if (change update "$req");then exit 3;fi;cmp before subs.json
alive(){ return 0; };finish(){ :; };start(){ cmp -s before subs.json; }
if (change delete "$req");then exit 4;fi;cmp before subs.json
alive(){ return 1; };change delete "$req";render mixed
grep -q 223.5.5.5 candidate.yaml
echo "# local edits" >>profile.yaml
render tproxy; grep -q "# local edits" candidate.yaml
! grep -q cc-v candidate.yaml || exit 8
echo "PASS: offline import, select, refresh, reset, reject, rollback, delete"
