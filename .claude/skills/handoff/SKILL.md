---
name: handoff
description: Produce a copy-pasteable prompt that lets a FRESH Claude Code session resume this work with zero re-discovery, next-work-first (what to do next, then where things are, then what shipped). Use when invoked as /handoff; when the user asks for "a prompt/handoff for a fresh session", to "continue this elsewhere", "pick up where we left off", or "hand this off"; or when open-items closes with "Safe to clear: no" because work is still in flight; and, in unattended mode, when the idle watcher's wake prompt (starting `idle-handoff:`) arrives or it is invoked as `/handoff unattended`. Plain end-of-session or before-/clear checks belong to open-items, which routes here when needed. It is a launch prompt for the next session, not a status report, not the open-items tracker, and not session reflection (that is reflect-session).
---

# Handoff

Generate a handoff the user will paste as the FIRST message of a new, cold Claude Code session. That session cannot see this conversation, so the handoff must carry everything needed to resume with zero re-discovery.

## Step 0 — run open-items capture first
Before writing the prompt, do the **Capture** step of the `open-items` skill, including its bus-message check: anything that passes its test (blocker, deferred decision, unfinished work, unanswered question) goes into `OPEN.md` or the project's own tracker. A handoff that never gets pasted is lost; the tracker is not. The handoff then carries only in-flight work and points at the tracker for the rest.

## Gather real state (don't rely on conversation memory alone)
- Identify the working project(s) and path(s) touched this session, as valid where the prompt is pasted: a box session's `/workspaces/…`, otherwise relative to the project root.
- If it's a git repo: `git -C <path> status -sb` and `git -C <path> log --oneline -10` — capture what shipped, what's dirty, ahead/behind origin.
- Note any live or external state that won't be obvious from the code: a paused/running service, a background job, something that needs a manual step on another machine, credentials/auth that expired.

## Shape — write it in THIS order
Forward-looking top: the next session needs to know what to DO before what was done.

1. **Next up** — the single next action, phrased as an instruction ("Implement X in `path`…"). If several, rank them and put the one to start with first. If nothing is genuinely pending, say so plainly — do not manufacture work.
2. **Where things are** — project path(s); the exact files / specs / plans / `file:line` that matter; non-obvious current state (dirty tree, ahead of origin, a service needing a manual step, pre-existing failures that are NOT the next session's to fix).
3. **Shipped this session** — terse bullets (commit hash + one line) so the work isn't redone.
4. **Watch out** — explicit out-of-scope, traps, and anything another agent is concurrently touching. Deferred items are not copied here: name the tracker file you wrote them to in Step 0 ("open items: see `OPEN.md`").

## Rules
- Tight and concrete. It's a launch prompt, not a status report. Name paths, hashes, `file:line` — the cold session can't see this chat.
- Carry only genuinely pending work; don't invent follow-ups.
- Match the user's terse, action-oriented style.
- Output ONLY the handoff, as a single fenced code block, ready to copy. No preamble, no commentary — except one line, below.
- Also put it in the user's clipboard per the Hand-overs rule in the user-level `CLAUDE.md` (host `Set-Clipboard`, box `bus.py clip` from the agent-bus skill, "on your clipboard" only on exit 0), and close with the one line that rule asks for: "Clipboard: handoff prompt, paste into the new session." If the route fails or is absent, say "chat only" instead.

If the user named a focus or constraints when invoking the skill, honor them (narrow the handoff to that thread).

## Unattended mode

Run unattended when the message that woke this turn, whether a hook's wake prompt or a user message, contains `idle-handoff:` (the idle watcher's prompt starts `idle-handoff: unattended idle handoff.`), or the skill was invoked as `/handoff unattended`. The idle watcher sends it to a session idle for about 55 minutes, so it can be cleared before the prompt cache goes cold. Nobody is watching, and the owner reads the result after `/clear`. Everything above applies, except:

- **Ask nothing.** No question and no `AskUserQuestion`. Where the attended path would ask, write the question into the handoff (or the tracker) for the next session.
- **No clipboard, no commit, no push.** Step 0 still writes the tracker. Leave those edits uncommitted, and follow the unattended limits in `open-items` Capture: no bus message is closed, and the still-open ids go under **Watch out**.
- **Write a file, not chat.** Write the prompt to `.claude/last-handoff.md` in the project root (the git top level of the working directory, else the working directory itself), overwriting any earlier one. Leave out the code fence. The first line is the header the loader reads, the UTC time in ISO 8601 with a `Z`:

  ```
  # handoff 2026-12-03T10:55:00Z
  ```

  Get the time from `date -u +%Y-%m-%dT%H:%M:%SZ`, not from memory.
- **Nothing in flight still gets a file.** Under the header, write one line, "Nothing in flight; start fresh.", and name the tracker ("Open items: see `OPEN.md`."). That way `/clear` is always safe.
- **Keep it out of git.** If `git check-ignore -q .claude/last-handoff.md` fails, append `.claude/last-handoff.md` to `.git/info/exclude`. Never edit `.gitignore`.
- **Touch nothing else.** The only files this run changes are the handoff file, the tracker and `.git/info/exclude`. End the turn with one line: "Handoff written: `.claude/last-handoff.md`".
