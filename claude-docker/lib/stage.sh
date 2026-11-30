# shellcheck shell=bash
# Stage broker hookup for --stage PROJECT, sourced by run.sh (spec 0002 REQ-5).
#
# Without --stage, stage_lookup asks the broker which stack, if any, serves the
# box's first workspace, and run.sh stages the box for it (spec 0015). A stage
# chosen that way never blocks a launch: any failure warns once and the box
# runs without stage. An explicit --stage still fails loudly.
#
# The box runs its project's compose stack through the host-side broker
# (dev-root tools/stage-broker), never through Docker: it drops requests in
# its own mailbox at /bus/.stage (STAGE_QUEUE). Which project a box may run
# comes from a registry entry the launcher writes outside the mailbox, keyed
# by the bus key, so the box can neither see nor change it.
#
# One live box per key. A live stage box holds an exclusive flock on
# ~/.cache/claude-docker/locks/stage-<key>.lock for as long as its launcher
# runs (fd 8, inherited by docker run); any running container labelled
# claude-docker.bus-key=<key> counts too, stage or not, since it shares the
# mailbox. With neither, an entry already in the registry is a crash leftover:
# its stack is torn down and the key registered afresh. Without flock (macOS)
# only the label check remains, and two launches racing the same key in the
# same second can both pass it.
#
# The broker runs on demand (spec 0013): every stage_start spawns a detached
# `watch --idle-exit 600`. A second one finds the broker's lock held and exits
# at once; the one that serves exits ten minutes after the last box and stack
# are gone. It must not inherit fd 8, or it would hold this key's lock for as
# long as it runs.
#
# stage_teardown runs from run.sh's EXIT trap, which bash also runs on HUP:
# the stack and its volumes go, and the registry entry with them.
#
# bash 3.2 compatible, like run.sh.

STAGE_KEY=
_stage_broker=
_stage_bus=
_stage_project=
_stage_auto=0

_stage_cli() {
  CLAUDE_DOCKER_BUS_DIR="$_stage_bus" python3 "$_stage_broker" "$@"
}

# _stage_fail MSG: say why the box gets no stage, release the key lock, and
# return 1. The caller exits on an explicit --stage and carries on otherwise.
_stage_fail() {
  exec 8>&-
  if [ "$_stage_auto" = 1 ]; then
    echo "claude-docker: no stage for $_stage_project: $1; launching without it" >&2
  else
    echo "claude-docker: --stage $_stage_project: $1" >&2
  fi
  return 1
}

# stage_lookup BROKER BUS DIR: print the project whose stack serves DIR and
# return 0; return 1, silently, when none does. Anything else (no pinned
# broker, several stacks, a broker error, a bad name) warns once and returns 1.
stage_lookup() {
  local out rc=0
  _stage_broker=$1
  _stage_bus=$2
  if [ ! -f "$_stage_broker" ]; then
    echo "claude-docker: no stage: no broker at $_stage_broker; install it on WSL:" \
      "python3 ${CLAUDE_DOCKER_DEV_ROOT:-<dev>}/tools/stage-broker/stage_broker.py install" >&2
    return 1
  fi
  out=$(_stage_cli lookup "$3" 2>&1) || rc=$?
  case "$rc:$out" in
    1:) return 1 ;;
    0:[a-z0-9]*) case "$out" in *[!a-z0-9_-]*) ;; *) printf '%s\n' "$out"; return 0 ;; esac ;;
  esac
  echo "claude-docker: no stage: broker lookup for $3 failed ($rc): $(printf '%s' "$out" | tr '\n' ' ')" >&2
  return 1
}

# Start a broker watch in its own session, detached from this terminal and
# from every lock this launcher holds. setsid is missing on macOS; nohup alone
# still survives the launcher.
_stage_watch() {
  local log="$HOME/.stage-broker/watch.log" setsid=
  mkdir -p "${log%/*}"
  command -v setsid >/dev/null 2>&1 && setsid=setsid
  CLAUDE_DOCKER_BUS_DIR="$_stage_bus" $setsid nohup python3 "$_stage_broker" \
    watch --idle-exit 600 >>"$log" 2>&1 </dev/null 8>&- &
}

# stage_start BROKER BUS KEY PROJECT [auto]: register this box, or say why not
# and return 1. On success STAGE_KEY is set and stage_teardown has work to do.
# With auto (the project came from stage_lookup) the reason is a warning.
stage_start() {
  local key=$3 locks out rc
  _stage_broker=$1
  _stage_bus=$2
  _stage_project=$4
  _stage_auto=0
  [ "${5:-}" = auto ] && _stage_auto=1
  if [ ! -f "$_stage_broker" ]; then
    _stage_fail "no broker at $_stage_broker; install it on WSL: python3 ${CLAUDE_DOCKER_DEV_ROOT:-<dev>}/tools/stage-broker/stage_broker.py install"
    return 1
  fi
  _stage_watch
  if command -v flock >/dev/null 2>&1; then
    locks="$HOME/.cache/claude-docker/locks"
    mkdir -p "$locks"
    exec 8>"$locks/stage-$key.lock"
    if ! flock -n 8; then
      _stage_fail "a live box already has the key $key"
      return 1
    fi
  fi
  if [ -n "$(docker ps -q --filter "label=claude-docker.bus-key=$key" 2>/dev/null)" ]; then
    _stage_fail "a running container already has the key $key"
    return 1
  fi
  rc=0
  out=$(_stage_cli register "$key" "$_stage_project" 2>&1) || rc=$?
  if [ "$rc" = 1 ]; then
    echo "claude-docker: stage: clearing a stale stack for $key (crash leftover)" >&2
    _stage_cli teardown "$key" >/dev/null 2>&1 || true
    rc=0
    out=$(_stage_cli register "$key" "$_stage_project" 2>&1) || rc=$?
  fi
  if [ "$rc" != 0 ]; then
    _stage_fail "$out"
    return 1
  fi
  STAGE_KEY=$key
}

# EXIT trap. Never fails. Quiet on success: after a HUP stderr is a dead
# terminal, and a failed write must not cost the teardown.
stage_teardown() {
  [ -n "$STAGE_KEY" ] || return 0
  _stage_cli teardown "$STAGE_KEY" >/dev/null 2>&1 \
    || echo "claude-docker: stage teardown failed; run: stage_broker.py teardown $STAGE_KEY" >&2 \
    || true
  STAGE_KEY=
}
