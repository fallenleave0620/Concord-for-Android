#!/bin/sh
set -eu
base=$PWD
d=$(mktemp -d);trap 'rm -rf "$d"' EXIT
mkdir -p "$d/internal/bin"
(cd tools/subctl && go build -o "$d/internal/bin/subctl" .)
cd "$d";M=$d;D=$d;B=true;mode=tun
cp "$base/concord/defaults/config.yaml" profile.yaml
printf "%048d\n" 0 > secret
ROOT=$PWD; R=$PWD; LOG=$ROOT/logs; L=$LOG; mkdir -p "$LOG" "$ROOT/rules"
for file in "$base"/concord/scripts/*.sh; do . "$file"; done
fail(){ exit 1; }
alive(){ return 1; }
cat >curl <<'MOCK'
#!/bin/sh
read -r arg; test "$arg" = "url = \"https://example.invalid/abc\"" || exit 1
case "$*" in *example.invalid*) exit 2;; esac
while [ "$#" -gt 0 ]; do
  if [ "$1" = -A ]; then echo "$2" >>agents; fi
  shift
done
printf 'HTTP/1.1 302 Found\r\nSubscription-Userinfo: total=30\r\n\r\nHTTP/2 200\r\n'
if [ ! -f noinfo ]; then printf 'subscription-userinfo: upload=3; download=5; total=10; expire=2000000000\r\n'; fi
printf '\r\n'
cat input
MOCK
chmod +x curl; export PATH="$d:$PATH"
change(){ sub_change "$1" "$(printf %s "$2" | base64 | tr -d "\n")"; }
printf "%s\n" "proxies: [{name: HK01, type: socks5, server: hk.example, port: 443}]" "rules: [MATCH]" "dns: {ipv6: true, nameserver: [10.0.0.1]}" >input
change save '{"Name":"A","URL":"https://example.invalid/abc"}'
id=$(jq -r ".Items|keys[0]" subs.json)
req=$(printf '{"ID":"%s"}' "$id")
list(){ internal/bin/subctl list; }
list | jq -e '.items[].usage == {used:8,total:10,expire:2000000000} and .items[].count == 1' >/dev/null
! list | grep -q '/abc' || exit 9
test "$(cat agents)" = clash.meta
change save "$(printf '{"ID":"%s","Name":"A","UserAgent":"My Agent/1"}' "$id")"
test "$(tail -n 1 agents)" = 'My Agent/1'
change save "$(printf '{"ID":"%s","Name":"A","UserAgent":"My Agent/1","Exclude":"hk02"}' "$id")"
test "$(wc -l < agents)" -eq 2
list | jq -e '.items[].settings | .UserAgent == "My Agent/1" and .Exclude == "hk02"' >/dev/null
if (change save "$(printf '{"ID":"%s","Name":"A","UserAgent":"bad\\r\\nheader"}' "$id")");then exit 10;fi
test "$(wc -l < agents)" -eq 2
touch noinfo
change update "$req"
list | jq -e '.items[] | has("usage") | not' >/dev/null
change select "$req";render tun;grep -q 10.0.0.1 candidate.yaml
test "$(grep -c "ipv6: false" candidate.yaml)" = 2
echo true >ipv6; render tun
test "$(grep -c "ipv6: true" candidate.yaml)" = 2
echo false >ipv6
grep -q GEOIP,CN,DIRECT candidate.yaml
render tproxy; grep -q RULE-SET,cc-v4 candidate.yaml; grep -q RULE-SET,cc-v6 candidate.yaml
! grep -q GEOIP candidate.yaml || exit 6
render tun; grep -q GEOSITE,cn,DIRECT candidate.yaml
! grep -q cc-v candidate.yaml || exit 7
change save "$(printf '{"ID":"%s","Name":"A","Override":true,"Servers":"8.8.8.8"}' "$id")"
sed -i s/10.0.0.1/10.0.0.2/ input
change update "$req";render tun;grep -q 8.8.8.8 candidate.yaml
change save "$(printf '{"ID":"%s","Name":"A"}' "$id")";render tun;grep -q 10.0.0.2 candidate.yaml
change save '{"Name":"B","URL":"https://example.invalid/abc"}'
alive(){ return 0; };finish(){ echo stop >>events; };start(){ echo start >>events; }
sed -i s/HK01/HK03/ input
sub_change update-all ""
test "$(cat events)" = "$(printf 'stop\nstart')"
jq -e '.Items | length == 2 and all(.[]; .Raw | contains("HK03"))' subs.json >/dev/null
cp subs.json before; echo broken >input
if (sub_change update-all "");then exit 11;fi
cmp before subs.json; test "$(wc -l <events)" -eq 2
alive(){ return 1; }
second=$(jq -r ".Items|keys[1]" subs.json)
change delete "$(printf '{"ID":"%s"}' "$second")"
cp subs.json before;echo broken >input
if (change update "$req");then exit 3;fi;cmp before subs.json
alive(){ return 0; };finish(){ :; };start(){ cmp -s before subs.json; }
if (change delete "$req");then exit 4;fi;cmp before subs.json
alive(){ return 1; };change delete "$req";render mixed
grep -q 223.5.5.5 candidate.yaml
sed -i '1s/Concord for Android/Concord Root/' profile.yaml
render tproxy; grep -q RULE-SET,cc-v4 candidate.yaml; grep -q RULE-SET,cc-v6 candidate.yaml
echo "# local edits" >>profile.yaml
render tproxy; grep -q "# local edits" candidate.yaml
! grep -q cc-v candidate.yaml || exit 8
echo "PASS: offline import, select, refresh, reset, reject, rollback, delete"
