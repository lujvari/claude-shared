# 0022 — Idle auto-handoff and cold marker

**Status:** parked (2026-12-03): owner is trialling Claude Code's built-in idle compaction for two weeks instead (bus `20261203T112732Z-d181ab`). Code and tests stay in `claude-docker/hooks/`, unwired. The live check of `cold` was not run after the `5096d76` fix.

## Purpose

A session left idle past the 1 h prompt-cache TTL pays a full cache rewrite when the owner returns (about $1.30 at 165k context on Opus 5.5). The owner can't tell in advance which of 12 boxes they won't come back to soon, and keep-alive pings are ruled out. So, just before the cache expires, a session with enough context wakes itself once, writes a handoff, and stops. When the owner returns, the statusline shows that the cache is cold and a handoff is ready. They run `/clear`, and the new session starts from the handoff instead of re-reading the old context. `/clear` stays manual. The kits box changes the `handoff` skill to match (the unattended mode and the contract file). The host wires the same hooks into its own settings after this ships. Requested by the host control session, 2026-12-03 (bus `20261203T095020Z-7d883e`).

## Requirements

- REQ-1: After a turn ends, if no user prompt, `/clear` or new session follows within `CLAUDE_IDLE_HANDOFF_SECONDS` (default 3300, i.e. 55 min), the session SHALL be woken once with a fixed prompt that asks for an unattended handoff to `.claude/last-handoff.md`.
- REQ-2: The wake SHALL NOT fire when any of these holds: the session's last recorded context is below `CLAUDE_IDLE_HANDOFF_MIN_TOKENS` (default 60000) or can't be read; a wake already fired since the last user prompt; or `.claude/last-handoff.md` was written after the last user prompt.
- REQ-3: A user prompt, a `/clear` or a new session in the same Claude Code process SHALL cancel a pending wake. A wake SHALL never fire while a turn is running.
- REQ-4: While a wake has fired and no user prompt has followed, a Bash or PowerShell tool call that runs `git commit` or `git push` SHALL be denied.
- REQ-5: The handoff file SHALL be `<project root>/.claude/last-handoff.md`, where the project root is the session cwd's git top level, or the cwd outside git. The hooks SHALL keep `.claude/last-handoff*.md` out of `git status` through the repo's `info/exclude`, without touching any tracked file.
- REQ-6: On a session start from `startup` or `clear`, if the handoff file exists and is newer than the last user prompt recorded for that project root, its text SHALL be injected as `additionalContext` and the file moved to `.claude/last-handoff.used.md`. If it is older, it SHALL be moved to `.claude/last-handoff.stale.md` without being injected. `resume` and `compact` leave it in place.
- REQ-7: The box statusline SHALL show `cold` on its tag line when the session's last main-thread model response is more than 60 min old, and `handoff ready` when the handoff file exists. Transcript writes that are not main-thread responses (the away recap, attachments) SHALL NOT reset that clock. The tags SHALL show only while the hooks are wired (`idle-handoff.py` appears in `~/.claude/settings.json`); with the script installed but unwired, a leftover handoff file is never consumed, so neither tag SHALL show.
- REQ-8: The hooks SHALL run on the Windows host as well as in a box: stdlib Python only, no `/proc` dependency for correctness, state under the user's `~/.claude`, and any hook error fails open (exit 0, no wake, no deny).

## Scenarios

### Scenario: Owner walks away from a big session
- **Given** a box session at 150k context whose last turn ended at 10:00
- **When** no prompt arrives by 10:55
- **Then** the session is woken, runs the handoff skill unattended, and writes `.claude/last-handoff.md`; no commit or push happens; no further wake fires

### Scenario: Owner returns at 11:30
- **Given** the handoff was written at 10:56 and the last API call was at 10:57
- **When** the statusline renders at 11:30
- **Then** the tag line shows `cold` and `handoff ready`; the owner runs `/clear`, the new session receives the handoff as context, and the file becomes `.claude/last-handoff.used.md`

### Scenario: Small session
- **Given** a session at 20k context
- **When** it is idle for 55 min
- **Then** no wake fires

### Scenario: Owner comes back at minute 40
- **Given** a pending wake
- **When** the owner submits a prompt at 10:40
- **Then** the wake is cancelled, and a new 55-minute wait starts when that turn ends

### Scenario: A stale handoff
- **Given** a handoff written yesterday, after which the owner kept prompting in the old session
- **When** a new session starts
- **Then** the file is moved to `.claude/last-handoff.stale.md` and is not injected

## Out of scope

- The `handoff` skill's unattended mode itself (kits box). This spec fixes only the wake prompt and the contract file path.
- Detecting that the owner is typing at the moment of the wake. Claude Code exposes no such signal; the risk is accepted (see the plan).
- Running `/clear` automatically.
- Wiring the host's own `settings.json` (host control session, from the README section this adds).
