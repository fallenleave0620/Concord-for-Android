stage_file() {
  [ -s "$1" ] && [ ! -L "$2" ] && [ ! -L "$2.new" ] || return 1
  if [ -f "$2" ] && cmp -s "$1" "$2" 2>/dev/null; then return 0; fi
  cp "$1" "$2.new" && mv -f "$2.new" "$2"
}
# A missing override uses the bundled file. Reject empty, non-regular or
# linked overrides rather than silently switching policy or following links.
stage_geo() {
  override=$ROOT/rules/$1
  if [ -e "$override" ] || [ -L "$override" ]; then
    if [ -L "$override" ] || [ ! -f "$override" ] || [ ! -s "$override" ]; then
      echo "Invalid Geo override: $override" >&2
      return 1
    fi
    stage_file "$override" "$H/$1"
  else
    stage_file "$M/internal/rules/$1" "$H/$1"
  fi
}
stage_rules() {
  stage_geo GeoSite.dat || return 1
  if [ "$1" = tproxy ]; then
    cn_read && mkdir -p "$H/providers" &&
      stage_file "$cndir/ipv4-cn-ip" "$H/providers/cc-v4.txt" &&
      stage_file "$cndir/ipv6-cn-ip" "$H/providers/cc-v6.txt"
  else
    stage_geo geoip.metadb
  fi
}

# One atomic pointer selects both families; use bundled lists until a successful update.
cn_read() {
  cnflags=00; cndir=$M/internal/rules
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
# Use the installed GKI module directly: KernelSU’s bin link is not always
# visible to boot services. Do not search PATH or execute staging copies.
cn_set_bin() (
  mod=/data/adb/modules/ipset
  bin=$mod/bin/ipset
  if [ -f "$bin" ] && [ -x "$bin" ] && [ ! -L "$bin" ] &&
     grep -qx id=ipset "$mod/module.prop" 2>/dev/null &&
     { [ "${1:-}" = cleanup ] || { [ ! -e "$mod/disable" ] && [ ! -e "$mod/remove" ]; }; }; then
    echo "$bin"; return 0
  fi
  for bin in /system/bin/ipset /system/xbin/ipset /vendor/bin/ipset; do
    if [ -f "$bin" ] && [ -x "$bin" ]; then echo "$bin"; return 0; fi
  done
  return 1
)
# Call after removing the CCORD_OUT chain. Keep ownership on busy/error so
# cleanup can be retried. Sets vanish at reboot; never destroy by stale name.
cn_set_cleanup() (
  case "$1" in 4|6) :;; *) return 1;; esac
  owner=cn$1.ipset
  [ -f "$owner" ] || return 0
  read -r boot name < "$owner" || return 1
  read -r current < /proc/sys/kernel/random/boot_id || return 1
  if [ "$current" = "$boot" ]; then
    case "$name" in CCORD$1_*) :;; *) return 1;; esac
    suffix=${name#*_}
    case "$suffix" in ""|*[!a-f0-9-]*) return 1;; esac
    [ "${#suffix}" = 18 ] || return 1
    bin=$(cn_set_bin cleanup) || return 1
    if ! "$bin" destroy "$name"; then
      names=$("$bin" list -name) || return 1
      if printf "%s\n" "$names" | grep -Fxq "$name"; then return 1; fi
    fi
  fi
  rm -f "$owner"
)
cn_try_set() (
  bin=$(cn_set_bin) || return 1
  case "$tf" in 4) family=inet;; 6) family=inet6;; *) return 1;; esac
  owner=cn$tf.ipset
  [ ! -e "$owner" ] || return 1
  read -r boot < /proc/sys/kernel/random/boot_id || return 1
  read -r uuid < /proc/sys/kernel/random/uuid || return 1
  name=CCORD${tf}_$(printf "%.18s" "$uuid")
  # Write the whole validated restore input first; a failed producer must not
  # leave a partially populated set attached to the chain.
  trap 'rm -f cn.set.batch' EXIT
  kawk -v setname="$name" '{print "add",setname,$0}' "$list" >cn.set.batch || return 1
  "$bin" create "$name" hash:net family "$family" hashsize 4096 maxelem 32768 || return 1
  if ! echo "$boot $name" > "$owner.next" || ! mv "$owner.next" "$owner"; then
    "$bin" destroy "$name"; return 1
  fi
  if "$bin" restore <cn.set.batch &&
     tm -A CCORD_OUT -m set --match-set "$name" dst -j RETURN; then
    return 0
  fi
  cn_set_cleanup "$tf" || :
  return 1
)
cn_apply() {
  cn_read || return 1
  case "$tf:$cnflags" in 4:1?|6:?1) :;; *) return 0;; esac
  list="$cndir/ipv$tf-cn-ip"
  cn_validate "$tf" "$list" || return 1
  cn_try_set 2>/dev/null && return 0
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
