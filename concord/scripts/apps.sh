# Primary user only. Resolve package names at each start, never persist UID identity.
kawk() {
  if command -v awk >/dev/null; then awk "$@"; return; fi
  for bb in /data/adb/ksu/bin/busybox /data/adb/magisk/busybox; do
    if [ -x "$bb" ]; then "$bb" awk "$@"; return; fi
  done
  return 1
}
# Binder forwards stdin/stdout/stderr to system_server. Capture stdout in
# command substitution and never pass private boot/upgrade logs to Binder.
package_list() {
  cmd package list packages -U "$@" --user 0 </dev/null 2>/dev/null
}
packages() {
  raw=$(package_list) || return 1
  printf '%s\n' "$raw" | kawk '
    /^package:[a-zA-Z0-9_.]+ uid:[0-9]+/ {
      split($1,p,":"); split($2,u,":"); if (u[2]>=10000 && u[2]<=99999) { print p[2],u[2]; n++ }
    } END { if (!n) exit 1 }'
}
# Display system UIDs too, but never include them in packages() for routing.
app_catalog() {
  system=$(package_list -s) || return 1
  user=$(package_list -3) || return 1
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

apps_change() {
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
  echo "已保存应用策略"
}
