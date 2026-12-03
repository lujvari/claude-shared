# Plan 0022 — Idle auto-handoff and cold marker

**Spec:** specs/0022-idle-auto-handoff.md
**Effort:** moderate
**Status:** parked (2026-12-03): owner is trialling Claude Code's built-in idle compaction for two weeks instead (bus `20261203T112732Z-d181ab`). Code and tests stay in `claude-docker/hooks/`, unwired. The live check of `cold` was not run after the `5096d76` fix.

## Approach

One stdlib script, `claude-docker/hooks/idle-handoff.py`, with a subcommand per hook event, in the style of `session-worklog.py`. It keeps state in `~/.claude/idle-handoff/` (override: `CLAUDE_IDLE_HANDOFF_STATE`). That directory is on the shared home volume in a box and plain `~/.claude` on the host.

- **Session key.** Use the Claude Code process (hostname-pid-starttime from `/proc`, the same as `bus.py`'s `claude_process()`), because `session_id` changes on `/clear` and `--resume` within one process. Where `/proc` is missing (Windows host), fall back to `session_id`. To keep `/clear` cancelling a wait there too, `start` also records the newest `session_id` for each host and cwd, and a waiter exits once that differs from its own (REQ-3, REQ-8).
- **`stop`** (Stop, `asyncRewake: true`, `timeout: 3500`). Writes a fresh random token to `<key>.json` and remembers the stop time. Every 5 s it checks that the token is still its own, the newest session for its cwd is still its own, and (on POSIX) its parent is still alive. At the deadline it checks REQ-2. It reads the context size from the last `usage` in the transcript (input + cache read + cache creation); if that can't be parsed, it doesn't fire. When REQ-2 passes, it sets `fired`, ensures the exclude lines exist, prints the wake prompt to stderr and exits 2. Every other outcome exits 0. The newest-token-wins rule keeps one waiter per process, and Stop never fires mid-turn, so a wake can't land in a running turn (REQ-1, REQ-3).
- **`prompt`** (UserPromptSubmit). New token (cancels the waiter), clears `fired`, and records `last_prompt` for the project root. Two prompts are not user prompts:
  - **The wake turn's own prompt.** The live check showed asyncRewake starts the wake turn through UserPromptSubmit, with the stderr text wrapped in a task-notification. Treating it as a prompt re-armed the session, which lifted the guard (REQ-4) and left "once per idle period" resting on the fresh-handoff check alone. So `stop` stores the exact wake text in the session state with `fired`. `prompt` returns without re-arming or recording when `fired` is set and the prompt contains that text. Matching the stored text also covers a custom `CLAUDE_IDLE_HANDOFF_PROMPT`. A time window was rejected: it would swallow a real prompt sent right after a wake.
  - **`/clear`.** Claude Code does report it, and the live check showed the old exact-`/clear` test missed it: the handoff written at 10:30 was moved to `.stale.md` by the 10:37 `/clear`. `/clear` is now matched as `/clear` with optional args or as the `<command-name>/clear</command-name>` form the transcript records.
- **`start`** (SessionStart, every source). New token, newest session for this cwd, exclude lines. On `startup` or `clear` it applies REQ-6 and prints `{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":…}}`.
- **`guard`** (PreToolUse `Bash`; on the host `Bash|PowerShell`). While `fired` is set, denies a command matching `git … commit` or `git … push` (REQ-4). It accepts the PowerShell tool too: the host's smoke test found a wake-turn commit through PowerShell went unguarded (bus `20261203T104144Z-675777`). The same pattern fits PowerShell syntax, since `;` and `|` are already statement breaks.
- **`tags`** (called by the statusline wrapper with the statusline JSON). Prints `cold` when the timestamp of the last main-thread `assistant` entry in the transcript tail is more than 3600 s old (the transcript's mtime when no entry has one). The second live check showed mtime is the wrong clock: Claude Code writes a `system` `away_summary` entry about 3 min into an idle spell, with no main-loop `api-request` beside it, so that write left the cache untouched but reset the mtime clock and hid `cold`. It prints `handoff ready` when the handoff file exists under `workspace.current_dir` / `cwd`. The tail scan is shared with the context-size read in `stop`. The wrapper's `WRAP` heredoc in `run.sh` adds those to line 2 in cyan and green, and only when the hook file exists and `~/.claude/settings.json` names it (REQ-7; added at parking, when a leftover handoff in an unwired box showed `handoff ready` for good).
- **Wake prompt** (env override `CLAUDE_IDLE_HANDOFF_PROMPT`): `idle-handoff: unattended idle handoff. This session has been idle 55 min and its prompt cache expires soon. Run the handoff skill in unattended mode: write the resume prompt to .claude/last-handoff.md in the project root, ask no questions, and do not commit or push. Then stop.` The trigger phrase is "unattended idle handoff"; the host is asked to forward it to `laslo.kits`.
- **Accepted risk.** If the owner is mid-typing at minute 55, the wake still fires. The turn only writes a file, and their prompt runs after it.

## Changes

- `claude-docker/hooks/idle-handoff.py`: new.
- `claude-docker/hooks/test_idle_handoff.py`: new. Covers the waiter's fire and no-fire cases (with a short `CLAUDE_IDLE_HANDOFF_SECONDS`), cancel by prompt and by start, once per idle period, an existing fresh handoff, `/clear` not recorded, start injecting or moving aside, guard, tags, the exclude lines, and fail-open on bad input.
- `claude-docker/examples/settings.docker.json`: wiring for Stop, UserPromptSubmit, SessionStart and PreToolUse `Bash`.
- `claude-docker/run.sh`: the `WRAP` heredoc and the comment above it.
- `claude-docker/lib/test_statusline.py`: tag-line cases with a stub `tags` script.
- `claude-docker/README.md`: a new "Idle auto-handoff" section, covering the behaviour, the knobs, the host wiring (PowerShell-safe commands) and the accepted risk. The statusline section mentions the new tags.
- `specs/CURRENT.md` (closeout): a new topic section.

## Steps

1. The script and its tests. Proof: `python3 -m unittest discover -s claude-docker/hooks` passes.
2. The wrapper and its tests. Proof: `python3 -m unittest discover -s claude-docker/lib` passes. Also pipe a real statusline JSON from this box through the new wrapper.
3. The settings example and README. Proof: the JSON parses, and a dry run of each wired command with a sample stdin exits 0.
4. Commit and push. Ask the host on the bus to copy the wiring into its `settings.docker.json` (which is host-owned and mounted read-only), to forward the trigger phrase to kits, and to relaunch `cd-tools`.
5. Live checks after relaunch, with `CLAUDE_IDLE_HANDOFF_SECONDS=120`: the wake fires once, the handoff is written, the guard holds, `/clear` injects the handoff, and the statusline tags show.

## Acceptance Checklist

- [x] REQ-1, REQ-2, REQ-3: the unit tests cover fire, no-fire (small context, already fired, fresh handoff, unreadable transcript) and cancel (prompt, start, new session for the cwd). — verified 2026-12-03: `StopTest` (15 cases, incl. newest-Stop-wins and another process not cancelling).
- [x] REQ-4: the unit tests cover `git commit`/`git push` denied while fired, allowed after a prompt, and other commands allowed. — verified: `GuardTest`.
- [x] REQ-5: the unit tests check the exclude lines are written once and that `git status --porcelain` stays clean with a handoff file present. — verified: `test_git_status_stays_clean`, `test_wake_writes_exclude`, `test_outside_git_uses_cwd`.
- [x] REQ-6: the unit tests cover fresh → injected + `.used.md`, stale → `.stale.md`, and `resume` → untouched. — verified: `StartTest`, incl. a `/clear` prompt not making the handoff stale.
- [x] REQ-7: the statusline tests cover `cold`, `handoff ready`, both, and the hook missing. — verified: `TagsTest` and five new `lib/test_statusline.py` cases; `tags` on this box's live transcript printed cyan `cold` with a 0.5 s threshold, nothing at the default.
- [x] REQ-8: the unit tests cover the `session_id` fallback with no `/proc` and fail-open on garbage stdin. — verified: `test_no_proc_fallback_*`, `MainTest` (garbage stdin and unknown subcommand exit 0). Live context estimate on this session: 129,716 tokens.
- [ ] Live, in a relaunched box with a 120 s idle: the wake fires once, `.claude/last-handoff.md` is written, there is no commit, the tags show, and `/clear` injects the handoff.
- [x] Tests pass: `python3 -m unittest discover -s claude-docker/lib` and `-s claude-docker/hooks`. — verified 2026-12-03: lib 113 OK (1 skipped), hooks 56 OK; re-run after the live-check fixes: lib 113 OK, hooks 59 OK.
