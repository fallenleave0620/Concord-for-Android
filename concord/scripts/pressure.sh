# Read-only snapshot. Counts cover the retained log window, not process lifetime.
pressure() (
  exec 2>/dev/null
  set -- $(metrics)
  peak=-1
  if diag_alive && [ -r "/proc/$pid/status" ]; then
    peak=$(kawk '$1=="VmHWM:" && $2~/^[0-9]+$/ && $3=="kB" { print $2; exit }' "/proc/$pid/status") || peak=-1
  fi
  available=$(kawk '$1=="MemAvailable:" && $2~/^[0-9]+$/ && $3=="kB" { print $2; exit }' /proc/meminfo) || available=-1
  # The service rotates core.log before launch. Offline, only the last run is available.
  {
    if [ -f "$L/core.log" ] && [ ! -L "$L/core.log" ] && tail -c 262144 "$L/core.log"; then
      printf "\nREAD_OK\n"
    else
      printf "\nREAD_FAILED\n"
    fi
  } | kawk -v uptime="${1:--1}" -v rss="${2:--1}" -v peak="${peak:--1}" -v available="${available:--1}" '
    function event(s) { recent[n++ % 12]=s }
    /^\[WARNING\] \[OOM\] memory pressure armed; shedding shared pools( |$)/ {armed++; event("压力升高，回收共享池")}
    /^\[WARNING\] \[OOM\] memory limit triggered \(report-only\); keeping active connections( |$)/ {gentle++; event("达到阈值，保留现有连接")}
    /^\[ERROR\] \[OOM\] memory watchdog triggered; closed connections and released caches( |$)/ {active++; event("主动保护，清理连接及缓存")}
    /^\[INFO\] \[OOM\] memory pressure eased( |$)/ {eased++; event("内存压力缓解")}
    /^\[WARNING\] \[OOM\] the candidate configuration cannot start the watchdog:/ {event("无法启动内存保护，请检查内存读取权限")}
    {ok=($0=="READ_OK")}
    END {
      if (!ok) { armed=gentle=active=eased=-1; n=0 }
      printf "{\"rss\":%.0f,\"peak\":%.0f,\"available\":%.0f,\"uptime\":%.0f,",rss,peak,available,uptime
      printf "\"armed\":%d,\"gentle\":%d,\"active\":%d,\"eased\":%d,\"events\":[",armed,gentle,active,eased
      for (i=n-1;i>=0 && i>=n-12;i--) printf "%s\"%s\"", (i==n-1 ? "" : ","),recent[i % 12]
      print "]}"
    }
  '
)
