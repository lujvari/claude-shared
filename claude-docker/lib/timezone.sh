# shellcheck shell=bash
# The zone a box runs in (spec 0027): CLAUDE_DOCKER_TZ when it is a usable
# zone name, else the launch host's own zone (the /etc/localtime link, which
# WSL keeps in step with Windows, then /etc/timezone), else UTC. run.sh passes
# it as TZ; the image ships /usr/share/zoneinfo, so TZ alone is enough.
# Never fails. Arguments override the two host paths, for tests.
tz_valid() {
  case "$1" in
    ''|/*|*..*|*[!A-Za-z0-9_+/-]*) return 1 ;;
  esac
  return 0
}

host_tz() {
  local localtime=${1:-/etc/localtime} tzfile=${2:-/etc/timezone} target name=
  if [ -n "${CLAUDE_DOCKER_TZ:-}" ]; then
    if tz_valid "$CLAUDE_DOCKER_TZ"; then
      printf '%s\n' "$CLAUDE_DOCKER_TZ"
      return 0
    fi
    echo "claude-docker: CLAUDE_DOCKER_TZ='$CLAUDE_DOCKER_TZ' is not a zone name; box runs on UTC" >&2
    printf 'UTC\n'
    return 0
  fi
  target=$(readlink -f "$localtime" 2>/dev/null) || target=
  case "$target" in
    */zoneinfo/*) name=${target##*/zoneinfo/} ;;
  esac
  if ! tz_valid "$name" && [ -r "$tzfile" ]; then
    IFS= read -r name < "$tzfile" 2>/dev/null || true
  fi
  if tz_valid "$name"; then
    printf '%s\n' "$name"
  else
    printf 'UTC\n'
  fi
  return 0
}
