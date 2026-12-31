#!/bin/sh
set -eu
src=$PWD/concord/scripts
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
L=$tmp/logs; B=$tmp/core
mkdir -p "$L" mock/proc/23
sed 's|/proc/|mock/proc/|g' "$src/diagnostics.sh" "$src/pressure.sh" > probes.sh
. ./probes.sh
kawk() { awk "$@"; }
pressure | grep -q '"rss":-1,"peak":-1,"available":-1,"uptime":-1,"armed":-1.*"events":\[\]'
echo 23 >pid; cp /bin/true "$B"; ln -s "$B" mock/proc/23/exe
echo "200.75 0.00" > mock/proc/uptime
awk 'BEGIN {printf "23 (a ) b) S "; for(i=4;i<22;i++) printf "0 "; print 10050}' >mock/proc/23/stat
printf "VmRSS: 123456 kB\nVmHWM: 223456 kB\n" > mock/proc/23/status
echo "MemAvailable: 987654 kB" >mock/proc/meminfo
cat > "$L/core.log" <<'EOF'
[INFO] [OOM] memory pressure eased
EOF
awk 'BEGIN { for (i=0;i<30000;i++) print "unrelated" }' >>"$L/core.log"
cat >> "$L/core.log" <<'EOF'
[WARNING] [OOM] memory pressure armed; shedding shared pools and MITM bodies usage=PRIVATE
[WARNING] [OOM] memory limit triggered (report-only); keeping active connections secret=PRIVATE
[ERROR] [OOM] memory watchdog triggered; closed connections and released caches usage=PRIVATE
[INFO] [OOM] memory pressure eased usage=PRIVATE
[WARNING] unrelated [OOM] memory pressure armed; shedding shared pools
EOF
pressure >result
node -e 'const p=JSON.parse(require("fs").readFileSync("result")); const a=require("assert");a.deepStrictEqual([p.rss,p.peak,p.available,p.uptime,p.armed,p.gentle,p.active,p.eased],[123456,223456,987654,100,1,1,1,1]);a.equal(p.events.length,4);a(p.events[0].includes("缓解"));a(!JSON.stringify(p).includes("PRIVATE"))'
rm pid
awk 'BEGIN { for (i=0;i<19;i++) print "[INFO] [OOM] memory pressure eased" }' >>"$L/core.log"
pressure >result
node -e 'const p=JSON.parse(require("fs").readFileSync("result")); const a=require("assert");a.equal(p.events.length,12);a.equal(p.eased,20);a.deepStrictEqual([p.rss,p.peak,p.uptime],[-1,-1,-1])'
mv "$L/core.log" old; ln -s "$tmp/old" "$L/core.log"
pressure | grep -q '"armed":-1'
echo "PASS: pressure metrics, bounded log events, offline status and sanitization"
