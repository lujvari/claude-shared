#!/usr/bin/env python3
"""Idle auto-handoff: wake an idle session once before its prompt cache goes
cold, so it can write a handoff; inject that handoff into the next session
(spec 0022).

One subcommand per hook event:

  stop    Stop, with "asyncRewake": true and a timeout above the idle wait.
          Waits CLAUDE_IDLE_HANDOFF_SECONDS (default 3300). If nothing
          cancelled it and the session is big enough, it prints the wake
          prompt to stderr and exits 2, which wakes the session.
  prompt  UserPromptSubmit. Cancels a pending wake, re-arms "once per idle
          period", records the project's last prompt time. The wake turn's
          own prompt (and /clear) is not a user prompt and is skipped.
  start   SessionStart. Cancels a pending wake. On startup/clear it injects
          a fresh .claude/last-handoff.md as additionalContext and moves it
          to .used.md (a stale one goes to .stale.md, not injected).
  guard   PreToolUse on Bash or PowerShell. Denies git commit/push while a wake has fired
          and no user prompt has followed.
  tags    Statusline helper: reads the statusline JSON, prints a coloured
          `cold` (no main-thread response for CLAUDE_IDLE_COLD_SECONDS,
          default 3600) and/or `handoff ready`.

State lives in ~/.claude/idle-handoff/ (CLAUDE_IDLE_HANDOFF_STATE). The
session key is the Claude Code process where /proc exists (session_id changes
on /clear and --resume inside one process), else session_id plus a "newest
session for this cwd" record. Stdlib only; every error fails open: exit 0,
no wake, no deny.
"""

import hashlib
import json
import os
import re
import socket
import subprocess
import sys
import time
import uuid
from datetime import datetime
from pathlib import Path

HANDOFF = Path(".claude") / "last-handoff.md"
USED = Path(".claude") / "last-handoff.used.md"
STALE = Path(".claude") / "last-handoff.stale.md"
EXCLUDE_LINE = "/.claude/last-handoff*.md"
WAKE_EXIT = 2

DEFAULT_PROMPT = (
    "idle-handoff: unattended idle handoff. This session has been idle "
    "{minutes} min and its prompt cache expires soon. Run the handoff skill "
    "in unattended mode: write the resume prompt to .claude/last-handoff.md "
    "in the project root, ask no questions, and do not commit or push. "
    "Then stop."
)

GIT_WRITE = re.compile(r"\bgit\b[^|;&\n]*?\s(commit|push)\b")

CYAN, GREEN, RESET = "\033[36m", "\033[32m", "\033[0m"


# --- environment knobs -------------------------------------------------------

def env_num(name, default):
    try:
        return float(os.environ.get(name, "") or default)
    except ValueError:
        return float(default)


def state_dir() -> Path:
    d = os.environ.get("CLAUDE_IDLE_HANDOFF_STATE")
    return Path(d) if d else Path.home() / ".claude" / "idle-handoff"


# --- small file helpers ------------------------------------------------------

def load(path: Path) -> dict:
    try:
        d = json.loads(path.read_text(encoding="utf-8"))
        return d if isinstance(d, dict) else {}
    except (OSError, ValueError):
        return {}


def save(path: Path, data: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(path.name + ".%d.tmp" % os.getpid())
    tmp.write_text(json.dumps(data), encoding="utf-8")
    os.replace(tmp, path)


def digest(*parts) -> str:
    return hashlib.sha1("\0".join(parts).encode("utf-8")).hexdigest()[:16]


# --- session identity --------------------------------------------------------

def claude_process():
    """hostname-pid-starttime of the Claude Code process running this hook
    (same scheme as agent-bus bus.py). None where /proc is missing."""
    pid = os.getppid()
    for _ in range(8):
        try:
            stat = Path("/proc/%d/stat" % pid).read_text()
        except OSError:
            return None
        comm = stat[stat.index("(") + 1:stat.rindex(")")]
        rest = stat[stat.rindex(")") + 2:].split()
        if comm in ("claude", "node"):
            return "%s-%d-%s" % (socket.gethostname(), pid, rest[19])
        pid = int(rest[1])
        if pid <= 0:
            return None
    return None


def session_key(hook: dict):
    """(key, by_process)."""
    proc = claude_process()
    key = proc or str(hook.get("session_id") or "nosession")
    return re.sub(r"[^A-Za-z0-9_-]", "", key), proc is not None


def sess_path(key: str) -> Path:
    return state_dir() / ("sess-%s.json" % key)


def cwd_path(cwd: str) -> Path:
    return state_dir() / ("cwd-%s.json" % digest(socket.gethostname(), cwd))


def proj_path(root: Path) -> Path:
    return state_dir() / ("proj-%s.json" % digest(str(root)))


def rearm(hook: dict) -> None:
    """New token (cancels any waiter), fired cleared, newest session for cwd."""
    key, _ = session_key(hook)
    save(sess_path(key), {"token": uuid.uuid4().hex, "fired": False})
    cwd, sid = hook.get("cwd"), hook.get("session_id")
    if cwd and sid:
        save(cwd_path(cwd), {"session_id": sid})


# --- project root and git exclude --------------------------------------------

def git(cwd, *args):
    try:
        r = subprocess.run(["git", "-C", str(cwd), *args], capture_output=True,
                           text=True, timeout=5)
    except (OSError, subprocess.SubprocessError):
        return None
    return r.stdout.strip() if r.returncode == 0 else None


def project_root(cwd) -> Path:
    cwd = cwd or os.getcwd()
    top = git(cwd, "rev-parse", "--show-toplevel")
    return Path(top) if top else Path(cwd)


def ensure_exclude(root: Path) -> None:
    rel = git(root, "rev-parse", "--git-path", "info/exclude")
    if not rel:
        return
    path = Path(rel) if os.path.isabs(rel) else root / rel
    try:
        text = path.read_text(encoding="utf-8") if path.exists() else ""
        if EXCLUDE_LINE in text.splitlines():
            return
        path.parent.mkdir(parents=True, exist_ok=True)
        sep = "" if not text or text.endswith("\n") else "\n"
        path.write_text(text + sep + EXCLUDE_LINE + "\n", encoding="utf-8")
    except OSError:
        pass


def last_prompt(root: Path):
    v = load(proj_path(root)).get("last_prompt")
    return v if isinstance(v, (int, float)) else None


def handoff_is_fresh(root: Path) -> bool:
    """The handoff file exists and was written after the last user prompt
    (or no prompt is on record)."""
    try:
        mtime = (root / HANDOFF).stat().st_mtime
    except OSError:
        return False
    lp = last_prompt(root)
    return lp is None or mtime > lp


# --- transcript --------------------------------------------------------------

def last_response(transcript):
    """The last main-thread assistant entry in the transcript tail, or None."""
    if not transcript:
        return None
    try:
        with open(transcript, "rb") as f:
            f.seek(0, 2)
            f.seek(max(0, f.tell() - 4_000_000))
            lines = f.read().decode("utf-8", "replace").splitlines()
    except OSError:
        return None
    for line in reversed(lines):
        try:
            d = json.loads(line)
        except ValueError:
            continue
        if isinstance(d, dict) and d.get("type") == "assistant" \
                and not d.get("isSidechain"):
            return d
    return None


def context_tokens(transcript):
    """Input-side tokens of the last main-thread API call, or None."""
    d = last_response(transcript)
    if d is None:
        return None
    u = (d.get("message") or {}).get("usage") or {}
    try:
        return int(u.get("input_tokens", 0)) \
            + int(u.get("cache_read_input_tokens", 0)) \
            + int(u.get("cache_creation_input_tokens", 0))
    except (TypeError, ValueError, AttributeError):
        return None


def last_response_time(transcript):
    """Epoch seconds of the last main-thread response: the cache's last write.

    Falls back to the transcript's mtime when no entry carries a timestamp.
    Raises OSError when the transcript is missing."""
    d = last_response(transcript) or {}
    ts = d.get("timestamp")
    if isinstance(ts, str):
        try:
            return datetime.fromisoformat(ts.replace("Z", "+00:00")).timestamp()
        except ValueError:
            pass
    return os.path.getmtime(transcript)


# --- subcommands -------------------------------------------------------------

def cmd_stop(hook: dict) -> int:
    key, by_process = session_key(hook)
    sid = hook.get("session_id")
    cwd = hook.get("cwd") or os.getcwd()
    token = uuid.uuid4().hex
    state = load(sess_path(key))
    state["token"] = token
    save(sess_path(key), state)

    wait = env_num("CLAUDE_IDLE_HANDOFF_SECONDS", 3300)
    poll = env_num("CLAUDE_IDLE_HANDOFF_POLL", 5)
    ppid = os.getppid()
    deadline = time.time() + wait

    def still_mine() -> bool:
        if load(sess_path(key)).get("token") != token:
            return False
        if not by_process:
            newest = load(cwd_path(cwd)).get("session_id")
            if newest and sid and newest != sid:
                return False
        if os.name == "posix" and os.getppid() != ppid:
            return False
        return True

    while True:
        left = deadline - time.time()
        if left <= 0:
            break
        time.sleep(min(poll, left))
        if not still_mine():
            return 0

    state = load(sess_path(key))
    if state.get("fired"):
        return 0
    root = project_root(cwd)
    if handoff_is_fresh(root):
        return 0
    tokens = context_tokens(hook.get("transcript_path"))
    if tokens is None or tokens < env_num("CLAUDE_IDLE_HANDOFF_MIN_TOKENS", 60000):
        return 0
    if not still_mine():
        return 0
    template = os.environ.get("CLAUDE_IDLE_HANDOFF_PROMPT") or DEFAULT_PROMPT
    wake = template.replace("{minutes}", str(round(wait / 60)))
    state["fired"] = True
    state["wake"] = wake.strip()
    save(sess_path(key), state)
    ensure_exclude(root)
    sys.stderr.write(wake + "\n")
    return WAKE_EXIT


CLEAR_RE = re.compile(r"^/clear(\s|$)|<command-name>/clear</command-name>")


def is_wake_turn(hook: dict) -> bool:
    """The prompt that starts the wake turn itself: asyncRewake delivers the
    wake (the stderr text, wrapped) through UserPromptSubmit. It must neither
    re-arm nor count as a user prompt."""
    key, _ = session_key(hook)
    state = load(sess_path(key))
    wake = state.get("wake")
    return bool(state.get("fired") and isinstance(wake, str) and wake
                and wake in str(hook.get("prompt") or ""))


def cmd_prompt(hook: dict) -> int:
    if is_wake_turn(hook):
        return 0
    rearm(hook)
    if CLEAR_RE.search(str(hook.get("prompt") or "").strip()):
        return 0
    root = project_root(hook.get("cwd"))
    save(proj_path(root), {"last_prompt": time.time()})
    return 0


def cmd_start(hook: dict) -> int:
    rearm(hook)
    root = project_root(hook.get("cwd"))
    ensure_exclude(root)
    if hook.get("source") not in ("startup", "clear"):
        return 0
    src = root / HANDOFF
    if not src.exists():
        return 0
    if not handoff_is_fresh(root):
        os.replace(src, root / STALE)
        return 0
    text = src.read_text(encoding="utf-8", errors="replace")
    os.replace(src, root / USED)
    context = ("Handoff written by the idle auto-handoff of the previous "
               "session (now at .claude/last-handoff.used.md):\n\n" + text)
    print(json.dumps({"hookSpecificOutput": {
        "hookEventName": "SessionStart", "additionalContext": context}}))
    return 0


def cmd_guard(hook: dict) -> int:
    if hook.get("tool_name") not in (None, "Bash", "PowerShell"):
        return 0
    cmd = str((hook.get("tool_input") or {}).get("command") or "")
    if not GIT_WRITE.search(cmd):
        return 0
    key, _ = session_key(hook)
    if not load(sess_path(key)).get("fired"):
        return 0
    print(json.dumps({"hookSpecificOutput": {
        "hookEventName": "PreToolUse",
        "permissionDecision": "deny",
        "permissionDecisionReason":
            "idle-handoff: this is an unattended idle-handoff turn; it may "
            "write files but never commit or push. Leave that to the owner.",
    }}))
    return 0


def cmd_tags(status: dict) -> int:
    out = []
    tp = status.get("transcript_path")
    try:
        if tp and time.time() - last_response_time(tp) \
                > env_num("CLAUDE_IDLE_COLD_SECONDS", 3600):
            out.append(CYAN + "cold" + RESET)
    except OSError:
        pass
    cwd = (status.get("workspace") or {}).get("current_dir") or status.get("cwd")
    if cwd and (project_root(cwd) / HANDOFF).exists():
        out.append(GREEN + "handoff ready" + RESET)
    sys.stdout.write(" ".join(out))
    return 0


COMMANDS = {"stop": cmd_stop, "prompt": cmd_prompt, "start": cmd_start,
            "guard": cmd_guard, "tags": cmd_tags}


def main(argv) -> int:
    if len(argv) < 2 or argv[1] not in COMMANDS:
        sys.stderr.write("usage: idle-handoff.py {%s}\n" % "|".join(COMMANDS))
        return 0
    try:
        raw = sys.stdin.read()
        hook = json.loads(raw) if raw.strip() else {}
        if not isinstance(hook, dict):
            return 0
        return COMMANDS[argv[1]](hook)
    except Exception as e:  # fail open, never wake or deny on a bug
        sys.stderr.write("idle-handoff: %s: %s\n" % (type(e).__name__, e))
        return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
