#!/system/bin/sh
umask 077
MOD=${0%/*}
ROOT=/data/adb/concord-root
mkdir -p "$ROOT/runtime" || exit 1
(
  until [ "$(getprop sys.boot_completed)" = 1 ]; do sleep 3; done
  sleep 5
  [ ! -e "$MOD/disable" ] && [ ! -e "$MOD/remove" ] || exit 0
  # Finalize the one-time layout change only after the previous module has stopped.
  if [ -f "$ROOT/.migrate" ]; then
    cd "$ROOT" || exit 1
    mkdir -p backups/legacy || exit 1
    if [ ! -f config.yaml ]; then "$MOD/internal/bin/subctl" state-init "$ROOT" || exit 1; fi
    "$MOD/internal/bin/subctl" state-export "$ROOT" "$ROOT/runtime" || exit 1
    for slot in cn.a cn.b; do
      if [ -d "$slot" ] && [ ! -e "runtime/$slot" ]; then cp -R "$slot" runtime/ || exit 1; fi
    done
    if [ -d home ] && [ ! -e cache ]; then mv home cache || exit 1; fi
    for f in mode secret apps cn.state subs.json profile.yaml home cn.a cn.b *.log pid running sockets candidate.yaml uid.ranges apps.active cn.batch cn4.undo cn6.undo own4 own6 ownredir tp4.* tp6.* sub.body lock; do
      [ -e "$f" ] || continue
      [ ! -e "backups/legacy/$f" ] || continue
      mv "$f" backups/legacy/ || exit 1
    done
    rm -f .migrate
  fi
  "$MOD/internal/bin/subctl" state-export "$ROOT" "$ROOT/runtime" || exit 1
  /system/bin/sh "$MOD/ctl.sh" start
) </dev/null >>"$ROOT/runtime/boot.log" 2>&1 &
