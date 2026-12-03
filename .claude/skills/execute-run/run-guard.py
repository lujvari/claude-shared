#!/usr/bin/env python3
"""run-guard: enforce an unattended execute-run's limits.

One hook script for PreToolUse, Stop and SessionEnd, wired in the project's
uncommitted .claude/settings.local.json (see settings.example.json beside this
file). It is active only while .claude/runs/ACTIVE exists AND names the hook
input's session_id, so a marker left behind by a killed session never guards a
later ordinary session. Marker: {"id": ..., "session_id": ..., "worktrees": [...]}.
execute-run writes session_id "pending"; the preflight probe binds it (claim()).

PreToolUse (main session and subagents; agent_id present means a subagent):
  * AskUserQuestion, mcp__*, and the Skills ship / slack-notify / agent-bus /
    prepare-run / review-run are denied.
  * Bash: `echo run-guard-probe` (the preflight self-test) is always denied.
    Pushing, remotes, network tools and publishing are denied for everyone;
    committing, branching, merging and resetting also for subagents.
  * Write / Edit / NotebookEdit: a subagent writes only under a worktree named in
    the marker; the orchestrator only under .claude/runs/.
Stop (main session): blocks while tasks are ready, the run is not on a
  3-blocked streak and the Log holds no `run-stop halt=`; otherwise allows the stop, notifies RUN_NOTIFY_URL, and
  deletes the marker. It is the run's single notifier. The ntfy URL comes from
  RUN_NOTIFY_URL or ~/.config/execute-run/notify-url (a secret either way).
SessionEnd: if the marker is still there, notifies "session ended mid-run" and
  keeps the marker for resume. A SIGKILL or container death fires nothing.

Every decision is appended to .claude/runs/<id>.guard.log.

Bash parsing is best-effort tokenisation, not a shell: a guard against an
over-eager model following a project skill that says "commit", not an
adversarial control. `python -c "...git push..."` gets past it; the loop's
containment check and the review gate are the backstops.

Stdlib only; runs as python3 in the box and python on a Windows host. Any
internal error allows the action and is logged; a broken guard can't pass the
preflight self-test, so no run starts on one.
Tests: test_run_guard.py beside this file.
"""

import datetime
import json
import os
import re
import shlex
import sys
import urllib.request

MARKER = os.path.join(".claude", "runs", "ACTIVE")
RUNS_DIR = os.path.join(".claude", "runs")
PROBE = "run-guard-probe"
NOTIFY_FILE = os.path.join("~", ".config", "execute-run", "notify-url")
STALL_LIMIT = 5  # consecutive Stop blocks with no tool call; Claude Code caps at 8

DENIED_SKILLS = {"ship", "slack-notify", "agent-bus", "prepare-run", "review-run"}
DENIED_COMMANDS = {"glab", "gh", "curl", "wget", "ssh", "scp", "rsync"}
DENIED_GIT = {"push", "remote"}
DENIED_GIT_SUBAGENT = {
    "commit", "switch", "checkout", "branch", "merge", "reset", "worktree",
    "rebase", "cherry-pick", "revert", "am", "tag", "pull", "update-ref",
    "symbolic-ref",
}
BRANCH_WRITE_FLAGS = {"-d", "-D", "--delete", "-m", "-M", "--move", "-c", "-C", "--copy",
                      "-f", "--force", "-u", "--set-upstream-to", "--unset-upstream",
                      "--edit-description", "-t", "--track", "--no-track"}
TAG_WRITE_FLAGS = {"-a", "--annotate", "-s", "--sign", "-u", "--local-user", "-f", "--force",
                   "-d", "--delete", "-m", "--message", "-F", "--file"}
# List mode: what follows is a pattern or a commit, not a name to create.
LIST_FLAGS = {"-l", "--list", "--contains", "--no-contains", "--merged", "--no-merged",
              "--points-at", "-a", "--all", "-r", "--remotes", "--show-current", "-v",
              "-vv", "--verbose", "-n"}
# Options that take a separate value, skipped while looking for git's subcommand.
GIT_VALUE_OPTS = {"-C", "-c", "--git-dir", "--work-tree", "--namespace",
                  "--exec-path", "--config-env"}
WRAPPERS = {"sudo", "env", "command", "exec", "nohup", "time", "nice", "xargs",
            "builtin", "stdbuf"}
SHELLS = {"bash", "sh", "zsh", "dash", "eval"}
SEPARATORS = {";", "&&", "||", "|", "&", "(", ")", "|&", ";;", "\n"}
ASSIGNMENT_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
HEREDOC_RE = re.compile(r"<<-?\s*(['\"]?)([A-Za-z_][A-Za-z0-9_]*)\1")
SUBST_RE = re.compile(r"\$\(([^()]*)\)|`([^`]*)`")


# --- run state ------------------------------------------------------------------

def project_root(data):
    """The checkout holding .claude/runs/ACTIVE: CLAUDE_PROJECT_DIR, else walk up from cwd."""
    env = os.environ.get("CLAUDE_PROJECT_DIR")
    if env and os.path.exists(os.path.join(env, MARKER)):
        return env
    d = os.path.abspath(data.get("cwd") or os.getcwd())
    while True:
        if os.path.exists(os.path.join(d, MARKER)):
            return d
        parent = os.path.dirname(d)
        if parent == d:
            return env
        d = parent


def load_marker(root):
    try:
        with open(os.path.join(root, MARKER), encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def is_probe(data):
    return (data.get("hook_event_name") == "PreToolUse" and not data.get("agent_id")
            and data.get("tool_name") == "Bash"
            and PROBE in str((data.get("tool_input") or {}).get("command") or ""))


def claim(root, marker, data):
    """Bind a "pending" marker to the session that runs the self-test probe.

    The model can't read its own session_id, so execute-run writes the marker
    with session_id "pending" and its probe call hands the id over.
    """
    session_id = data.get("session_id")
    if not session_id:
        return marker
    marker = dict(marker, session_id=session_id, transcript_path=data.get("transcript_path"))
    path = os.path.join(root, MARKER)
    with open(path + ".tmp", "w", encoding="utf-8") as f:
        json.dump(marker, f)
    os.replace(path + ".tmp", path)
    return marker


def ours(marker, data):
    """The hook fires in the claimed session: same session_id, or (in a subagent,
    whose session_id the docs leave open) the main session's transcript_path."""
    if marker.get("session_id") in (None, "", "pending"):
        return False
    if marker["session_id"] == data.get("session_id"):
        return True
    tp = marker.get("transcript_path")
    return bool(tp and data.get("agent_id") and tp == data.get("transcript_path"))


def norm(path, root):
    if not os.path.isabs(path):
        path = os.path.join(root, path)
    return os.path.normcase(os.path.realpath(path))


def under(path, base):
    return path == base or path.startswith(base.rstrip(os.sep) + os.sep)


def parse_tasks(text):
    """{task id: {"status": str, "depends": [ids]}} from the ## Tasks section."""
    tasks, current = {}, None
    for line in text.splitlines():
        m = re.match(r"^###\s+(T\d+)\b", line)
        if m:
            current = tasks.setdefault(m.group(1), {"status": "", "depends": []})
            continue
        if line.startswith("## "):
            current = None
            continue
        if current is None:
            continue
        m = re.match(r"^\s*-\s*Status:\s*(\w+)", line)
        if m:
            current["status"] = m.group(1).lower()
        m = re.match(r"^\s*-\s*Depends:\s*(.*)$", line)
        if m:
            current["depends"] = re.findall(r"T\d+", m.group(1))
    return tasks


def run_state(text):
    """(ready, unfinished, streak, halt, counts) for the Stop decision.

    ready: todo tasks whose dependencies are all done. unfinished: ready plus
    doing (a stop mid-task is premature too). streak: the last 3 done/blocked
    outcomes since the last run-start are all blocked. halt: the reason of a
    `run-stop halt=<reason>` since the last run-start (containment breach), or "".
    """
    tasks = parse_tasks(text)
    status = {t: v["status"] for t, v in tasks.items()}
    ready = [t for t, v in tasks.items()
             if v["status"] == "todo" and all(status.get(d) == "done" for d in v["depends"])]
    doing = [t for t, v in tasks.items() if v["status"] == "doing"]
    log = text.split("\n## Log", 1)[1] if "\n## Log" in text else ""
    since = log.rsplit("run-start", 1)[1] if "run-start" in log else log
    outcomes = re.findall(r"\bT\d+\s+(done|blocked)\b", since)
    streak = len(outcomes) >= 3 and all(o == "blocked" for o in outcomes[-3:])
    m = re.search(r"run-stop halt=(.*)", since)
    halt = (m.group(1).strip() or "unspecified") if m else ""
    counts = {}
    for s in status.values():
        counts[s] = counts.get(s, 0) + 1
    return ready, ready + doing, streak, halt, counts


# --- logging and notification ---------------------------------------------------

def now():
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def log(root, run_id, who, event, decision, detail=""):
    detail = " ".join(str(detail).split())[:160]
    line = f"{now()} {who} {event} {decision} {detail}".rstrip() + "\n"
    try:
        with open(os.path.join(root, RUNS_DIR, f"{run_id}.guard.log"), "a", encoding="utf-8") as f:
            f.write(line)
    except OSError:
        pass


def notify_url():
    """RUN_NOTIFY_URL, else the first line of ~/.config/execute-run/notify-url.

    The file is for boxes, whose launcher forwards no arbitrary env; it lives in
    the persistent home volume, where the owner places it themselves.
    """
    url = os.environ.get("RUN_NOTIFY_URL", "").strip()
    if url:
        return url
    try:
        with open(os.path.expanduser(NOTIFY_FILE), encoding="utf-8") as f:
            return f.readline().strip()
    except OSError:
        return ""


def notify(root, run_id, message):
    url = notify_url()
    if not url:
        log(root, run_id, "main", "notify", "off", "no RUN_NOTIFY_URL or notify-url file")
        return
    try:
        req = urllib.request.Request(url, data=message.encode("utf-8"), method="POST",
                                     headers={"Title": f"run {run_id}"})
        with urllib.request.urlopen(req, timeout=10) as resp:
            log(root, run_id, "main", "notify", "sent", f"status={resp.status} {message}")
    except Exception as e:  # noqa: BLE001 - a failed push must not break the stop
        log(root, run_id, "main", "notify", "failed", f"{type(e).__name__} {message}")


def stalled(root, run_id):
    """True after STALL_LIMIT consecutive Stop blocks with no tool call between them."""
    try:
        with open(os.path.join(root, RUNS_DIR, f"{run_id}.guard.log"), encoding="utf-8") as f:
            tail = f.readlines()[-(STALL_LIMIT + 5):]
    except OSError:
        return False
    n = 0
    for line in reversed(tail):
        parts = line.split()
        if len(parts) >= 4 and parts[2] == "Stop" and parts[3] == "block":
            n += 1
        elif len(parts) >= 3 and parts[2] == "PreToolUse":
            break
    return n >= STALL_LIMIT


# --- Bash -----------------------------------------------------------------------

def drop_heredoc_bodies(cmd):
    """Remove heredoc bodies: commit messages and written docs name commands as prose."""
    out, lines, i = [], cmd.split("\n"), 0
    while i < len(lines):
        line = lines[i]
        out.append(line)
        terms = [m.group(2) for m in HEREDOC_RE.finditer(line)]
        i += 1
        for term in terms:
            while i < len(lines) and lines[i].strip() != term:
                i += 1
            i += 1
    return "\n".join(out)


def tokens(cmd):
    # A newline ends a command; inside quotes the inserted ";" stays part of the word.
    cmd = cmd.replace("\\\r\n", " ").replace("\\\n", " ").replace("\n", " ; ")
    try:
        lex = shlex.shlex(cmd, posix=True, punctuation_chars=";&|()")
        lex.whitespace_split = True
        return list(lex)
    except ValueError:
        return cmd.replace(";", " ; ").replace("|", " | ").replace("&", " & ").split()


def segments(cmd, depth=0):
    """Yield argv lists, one per simple command, recursing into $(...), `...` and sh -c."""
    if depth > 4:
        return
    cmd = drop_heredoc_bodies(cmd)
    for m in SUBST_RE.finditer(cmd):
        yield from segments(m.group(1) or m.group(2) or "", depth + 1)
    argv = []
    for tok in tokens(cmd) + [";"]:
        if tok in SEPARATORS or set(tok) <= set(";&|()"):
            if argv:
                yield from expand(argv, depth)
            argv = []
        else:
            argv.append(tok)


def expand(argv, depth):
    argv = strip_wrappers(argv)
    if not argv:
        return
    yield argv
    if base(argv[0]) in SHELLS:
        for i, a in enumerate(argv[1:], 1):
            if base(argv[0]) == "eval" or (a.startswith("-") and "c" in a and i + 1 < len(argv)):
                inner = " ".join(argv[1:]) if base(argv[0]) == "eval" else argv[i + 1]
                yield from segments(inner, depth + 1)
                break


def base(word):
    name = re.split(r"[\\/]", word)[-1].lower().lstrip("\\")
    return name[:-4] if name.endswith(".exe") else name


def strip_wrappers(argv):
    i = 0
    while i < len(argv):
        w = base(argv[i])
        if ASSIGNMENT_RE.match(argv[i]):
            i += 1
        elif w in WRAPPERS:
            i += 1
            while i < len(argv) and (argv[i].startswith("-") or ASSIGNMENT_RE.match(argv[i])):
                i += 1
        elif w == "timeout":
            i += 1
            while i < len(argv) and (argv[i].startswith("-") or re.match(r"^\d", argv[i])):
                i += 1
        else:
            break
    return argv[i:]


def git_subcommand(argv):
    """(subcommand, its arguments), skipping git's own global options."""
    i = 1
    while i < len(argv):
        a = argv[i]
        if a in GIT_VALUE_OPTS:
            i += 2
        elif a.startswith("-"):
            i += 1
        else:
            return a, argv[i + 1:]
    return None, []


def git_read_only(sub, args):
    """True for the listing forms of the subagent-denied subcommands.

    `git branch`, `git tag` and `git worktree list` only read; an implementer
    checking where it stands shouldn't burn an attempt on a deny.
    """
    flags = {a.split("=")[0] for a in args if a.startswith("-")}
    positional = [a for a in args if not a.startswith("-")]
    if sub == "branch":
        if flags & BRANCH_WRITE_FLAGS:
            return False
        return not positional or bool(flags & LIST_FLAGS)
    if sub == "tag":
        return not args or bool(flags & LIST_FLAGS) and not flags & TAG_WRITE_FLAGS
    if sub == "worktree":
        return args[:1] == ["list"]
    return False


def check_bash(cmd, subagent):
    """Reason string to deny, or None."""
    for argv in segments(cmd or ""):
        if PROBE in argv:
            return "run-guard self-test probe: always denied while a run is active"
        name = base(argv[0])
        if name in DENIED_COMMANDS:
            return f"`{name}` is outward-facing; queue it under Queued actions"
        if argv[1:2] == ["publish"]:
            return "publishing is outward-facing; queue it under Queued actions"
        if name == "git":
            sub, args = git_subcommand(argv)
            if sub in DENIED_GIT:
                return f"`git {sub}` is outward-facing; queue it under Queued actions"
            if subagent and sub in DENIED_GIT_SUBAGENT and not git_read_only(sub, args):
                return (f"`git {sub}` is the orchestrator's job; leave changes uncommitted "
                        "in the worktree")
    return None


# --- decisions ------------------------------------------------------------------

def pre_tool_use(data, root, marker):
    """(decision, reason) for one tool call."""
    tool = data.get("tool_name") or ""
    tin = data.get("tool_input") or {}
    subagent = bool(data.get("agent_id"))
    if tool == "AskUserQuestion":
        return "deny", "unattended run: record a Question in the task file and continue"
    if tool.startswith("mcp__"):
        return "deny", "unattended run: MCP tools are off in v1"
    if tool == "Skill":
        name = str(tin.get("skill") or "").split(":")[-1].lstrip("/")
        if name in DENIED_SKILLS:
            return "deny", f"unattended run: the {name} skill is not available"
    if tool == "Bash":
        reason = check_bash(tin.get("command"), subagent)
        if reason:
            return "deny", "unattended run: " + reason
    if tool in ("Write", "Edit", "MultiEdit", "NotebookEdit"):
        path = tin.get("file_path") or tin.get("notebook_path") or ""
        target = norm(path, root)
        if subagent:
            allowed = [norm(w, root) for w in marker.get("worktrees") or []]
            where = "its task worktree"
        else:
            allowed = [norm(RUNS_DIR, root)]
            where = ".claude/runs/"
        if not any(under(target, a) for a in allowed):
            return "deny", f"unattended run: this caller writes only under {where}"
    return "allow", ""


def stop(data, root, marker):
    run_id = marker.get("id", "?")
    try:
        with open(os.path.join(root, RUNS_DIR, f"{run_id}.tasks.md"), encoding="utf-8") as f:
            text = f.read()
    except OSError:
        text = None
    if text is None:
        reason = "task file missing"
        ready, unfinished, streak, halt, counts = [], [], False, "", {}
    else:
        ready, unfinished, streak, halt, counts = run_state(text)
        reason = f"halted: {halt}" if halt else ""
    if unfinished and not streak and not halt and not stalled(root, run_id):
        log(root, run_id, "main", "Stop", "block", " ".join(unfinished))
        print(json.dumps({"decision": "block", "reason": (
            f"execute-run: {len(unfinished)} tasks ready ({', '.join(unfinished)}) - "
            "re-read the task file and continue")}))
        return
    if not reason:
        if streak:
            reason = "early stop: 3 blocked in a row"
        elif unfinished:
            reason = f"orchestrator stalled with {len(unfinished)} tasks ready"
        else:
            reason = "no task ready"
    summary = ", ".join(f"{n} {s}" for s, n in sorted(counts.items())) or "no tasks"
    log(root, run_id, "main", "Stop", "allow", reason)
    notify(root, run_id, f"run {run_id} stopped ({reason}): {summary}. Start review-run.")
    try:
        os.remove(os.path.join(root, MARKER))
    except OSError:
        pass


def session_end(data, root, marker):
    run_id = marker.get("id", "?")
    log(root, run_id, "main", "SessionEnd", "notify", data.get("reason", ""))
    notify(root, run_id, f"run {run_id} session ended mid-run; resume with /execute-run {run_id}")


def main():
    try:
        data = json.load(sys.stdin)
    except ValueError:
        return 0
    root = project_root(data)
    marker = load_marker(root) if root else None
    if marker and marker.get("session_id") == "pending" and is_probe(data):
        marker = claim(root, marker, data)
    if not marker or not ours(marker, data):
        return 0
    event = data.get("hook_event_name")
    run_id = marker.get("id", "?")
    who = f"agent:{data['agent_id']}" if data.get("agent_id") else "main"
    try:
        if event == "PreToolUse":
            decision, reason = pre_tool_use(data, root, marker)
            tin = data.get("tool_input") or {}
            detail = tin.get("command") or tin.get("file_path") or tin.get("skill") or ""
            log(root, run_id, who, "PreToolUse", decision,
                f"{data.get('tool_name')} {detail}")
            if decision == "deny":
                print(json.dumps({"hookSpecificOutput": {
                    "hookEventName": "PreToolUse",
                    "permissionDecision": "deny",
                    "permissionDecisionReason": reason,
                }}))
        elif event == "Stop" and not data.get("agent_id"):
            stop(data, root, marker)
        elif event == "SessionEnd":
            session_end(data, root, marker)
    except Exception as e:  # noqa: BLE001 - never break a session
        log(root, run_id, who, event or "?", "error", f"{type(e).__name__}: {e}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
