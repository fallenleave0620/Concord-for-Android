# A single rename commits the slot and tag together. Never replace the bundled TUN build.
select_core() {
  B=$M/internal/bin/concord
  core_dir=$ROOT/cores; core_slot=; core_tag=; core_tun=false
  [ ! -L "$core_dir" ] && [ -f "$core_dir/active" ] && [ ! -L "$core_dir/active" ] || return 0
  read -r slot_name slot_tag slot_cap < "$core_dir/active" || return 0
  case "$slot_name" in a|b) :;; *) return 0;; esac
  case "$slot_tag" in ""|*[!a-zA-Z0-9.+-]*) return 0;; esac
  [ ! -L "$core_dir/$slot_name" ] && [ -f "$core_dir/$slot_name" ] && [ -x "$core_dir/$slot_name" ] || return 0
  core_slot=$slot_name; core_tag=$slot_tag
  # Legacy two-field slots are ordinary CLI builds.
  if [ "$slot_cap" = tun ]; then core_tun=true; fi
  case "$1" in
    tun) if [ "$core_tun" = true ]; then B=$core_dir/$core_slot; fi;;
    mixed|redir|tproxy) B=$core_dir/$core_slot;;
  esac
}
core_trial() {
  [ -n "$core_slot" ] && [ "$B" = "$core_dir/$core_slot" ] || return 1
  previous=$(sed -n '2p' "$core_dir/active") || return 1
  [ -n "$previous" ]
}
core_commit() {
  printf "%s\n" "$1" >"$core_dir/active.new" && mv -f "$core_dir/active.new" "$core_dir/active"
}
core_status() {
  printf '{"installed":"%s","tun":%s}\n' "$core_tag" "$core_tun"
  exit 0
}
bundled_digest() {
  digest_line=$(sha256sum "$M/internal/bin/concord") || return 1
  printf "%s\n" "${digest_line%% *}"
}
core_check() {
  info=$("$M/internal/bin/subctl" core-check) || exit 1
  bundled=$(bundled_digest) || fail "内置核心校验失败"
  printf '{"installed":"%s","tun":%s,"bundled":"%s",%s\n' "$core_tag" "$core_tun" "$bundled" "${info#?}"
  exit 0
}
core_change() {
  if alive || [ -e pid ] || [ -e running ] || [ -e paused ]; then fail "请先停止服务"; fi
  select_core "$mode"
  [ ! -L "$core_dir" ] && mkdir -p "$core_dir" || fail "核心目录不可用"
  if [ "$1" = core-reset ]; then
    [ "$#" = 1 ] && rm -f "$core_dir/active" || fail "恢复失败"
    rm -f "$core_dir/a" "$core_dir/b" || fail "已恢复内置，但旧文件清理失败"
    echo "已恢复内置核心"; return 0
  fi
  [ "$#" = 3 ] || fail "请先确认正式版"
  bundled=$(bundled_digest) || fail "内置核心校验失败"
  [ "$3" != "$bundled" ] || fail "正式版与内置核心相同，无需下载"
  next_slot=a; [ "$core_slot" != a ] || next_slot=b
  (
    trap - EXIT
    stage_core=$(mktemp -d "$core_dir/install.XXXXXX") || exit 1
    trap 'rm -rf "$stage_core"' EXIT
    B=$stage_core/concord
    "$M/internal/bin/subctl" core-fetch "$2" "$3" "$B" || exit 1
    # Match the release workflow check before executing the verified asset.
    LC_ALL=C grep -aFq CONCORD_ROOT_TUN "$B" || fail "未检测到 Root TUN 补丁，原核心未更改"
    chmod 700 "$B" || exit 1
    export CONCORD_ROOT_TUN=1
    render "$mode" check >"$L/check.log" 2>&1 || fail "新核心预检失败，原核心未更改"
    # The second line is a one-shot fallback until the first successful launch.
    fallback="${core_slot:-builtin} $core_tag"
    if [ "$core_tun" = true ]; then fallback="$fallback tun"; fi
    printf "%s %s tun\n%s\n" "$next_slot" "$2" "$fallback" >"$stage_core/active" &&
      [ ! -d "$core_dir/$next_slot" ] && [ ! -d "$core_dir/active" ] &&
      mv -f "$B" "$core_dir/$next_slot" && mv -f "$stage_core/active" "$core_dir/active" || fail "切换核心失败"
  ) || exit 1
  echo "安装成功，启动服务后生效"
}
