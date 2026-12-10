# shellcheck shell=bash
# Sweep the host.XXXXXX launch stage dirs that killed launches left behind
# (spec 0026). run.sh writes its PID to <dir>/.owner; a dir whose owner is
# gone is removed. A dir with no .owner (pre-0026, or a launch caught between
# mktemp and writing it) goes only when it is over a day old and no
# claude-docker box runs at all. Never fails: every probe is handled.
stage_dirs_sweep() {
  local root=$1 d pid legacy= running
  for d in "$root"/host.*; do
    [ -d "$d" ] || continue
    if [ -f "$d/.owner" ]; then
      pid=$(cat "$d/.owner" 2>/dev/null) || pid=
      case "$pid" in ''|*[!0-9]*) continue ;; esac
      kill -0 "$pid" 2>/dev/null || rm -rf "$d" 2>/dev/null || true
    elif [ -n "$(find "$d" -maxdepth 0 -mmin +1440 2>/dev/null)" ]; then
      legacy="$legacy$d"$'\n'
    fi
  done
  [ -n "$legacy" ] || return 0
  command -v docker >/dev/null 2>&1 || return 0
  running=$(docker ps -q --filter label=claude-docker.box 2>/dev/null) || return 0
  [ -z "$running" ] || return 0
  while IFS= read -r d; do
    [ -z "$d" ] || rm -rf "$d" 2>/dev/null || true
  done <<STAGE_DIRS_EOF
$legacy
STAGE_DIRS_EOF
  return 0
}
