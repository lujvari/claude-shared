---
name: open-items
description: Report what is already open in this project, and capture what the current session is leaving open, into OPEN.md or whatever tracker the project documents. Use when asked "anything open?", when starting work in a project, before a /clear or a compaction, at the end of a session, or when /triage runs its per-repo cleanup pass. This is the default end-of-session check; when work is still in flight it routes to handoff, which runs this capture as its own first step. For recurring frictions worth codifying as a new skill or rule use reflect-session.
---

# Open items

Two directions, usually both in one session: read what is already open here, and
capture what this session leaves behind. The point of the second is the first —
a thread opened today should not be rediscovered from scratch next week.

The governing rule is `write-down-open-items`, delivered by the meta kit beside
this skill (under `.inat/rules/`). This skill executes that rule; if they ever
disagree, the rule wins and this file is what needs fixing.

## Read — "anything open?"

Find the project's tracker — take the first of these that applies:

1. **The project's own tracker, if it documents one.** `PROCESS.md`, `CLAUDE.md`
   or `CONTRIBUTING.md` may already say where open work lives — `myEntryPoint`
   sends defects to `BACKLOG.md` and session-scoped work to Tasks. Read that
   instead of `OPEN.md`, and do not create an `OPEN.md` alongside it.
2. **`OPEN.md`** in the project root, or `.claude/OPEN.md` in a repo other people
   work in.

Then, independently of which tracker you found, add **`PORTFOLIO.md`** at the dev
root — the current lane and parked list. Only a dev-root session can see it; skip
it silently when the mount doesn't reach it rather than reporting it as missing.

Report terse: what is open, and the next move for each. Nothing open is a good
answer — say it in one line rather than padding.

Do not report uncommitted or unpushed git state as open work; `git status` already
says that, and it resolves itself. Do not report work this same session finished.

If an item reads as though it has already been resolved, say so and name the check
that would confirm it — but leave it in place. Deleting is the dev-root session's
job (see below), not a scoped session's.

## Capture — before the session ends

One test per candidate: **would a cold session weeks from now have to re-derive
this?** That is the whole bar. In practice it catches a blocker or dependency on
somebody else, a decision deliberately deferred, work knowingly left unfinished,
and a question asked of the user and not yet answered, but never anything already
finished, or a reminder it leaves behind (token expiry, renewal).

Apply the test from this session's own vantage. Scoped to one
`/workspaces/<project>` mount you cannot grep siblings and `OPEN.md` is often the
only thing that survives, so something trivially re-derivable from the dev root can
be genuinely lost from in here. **Scoped and unsure: write it.**

Write each item so it stands alone weeks later with no context: what is open, and
what the next move is. "Fix caching" is not an item. In `OPEN.md`, one bullet per
item in this shape, so every session writes them alike and pruning can scan them:

```markdown
- **<topic>** — <what is open, and why it is stuck>. Next: <the move>.
```

Add `Blocked on: <who or what>` before `Next:` when the move is not yours to make.
No dates or status notes — the rule forbids them; progress rewrites the line.

Where it goes: the project's own tracker if it documents one; otherwise `OPEN.md`
in the project root for a solo repo, `.claude/OPEN.md` (with a `.git/info/exclude`
entry, never `.gitignore`) for a repo colleagues touch, and root `OPEN.md` for
anything that is not a git repo at all. Full tree in the rule.

Tell the user in one line that you wrote it. Don't read the file back to them.

**Bus messages.** Where the `agent-bus` skill is installed, also look for mail this
session read or acted on that is still open: the ids in this conversation, plus the
`inbox` entries marked seen by this side (the box's key, or `host:<project>`). If there
are any, ask once, in one question listing them, which to close. Recommend closing the
ones whose work is finished, and run `done` on the ones the user picks. While that
question is unanswered, the verdict is no.

**Unattended** (run from `handoff` in its unattended mode, triggered by the idle
watcher): ask nothing, commit nothing, and close no bus message. Write the tracker
as usual and leave the edits uncommitted. Instead of asking, hand the still-open
bus ids to `handoff` for its prompt, and write any question you would have put to
the user into the tracker.

## Pruning — dev-root sessions only

You are a dev-root session if `PORTFOLIO.md` and sibling projects are reachable.
Only then: verify in the repo whether an item actually resolved, move any durable
lesson to where someone would look for it — the project's `CLAUDE.md`, a `docs/`
page, a comment at the code it constrains — and then delete the item outright. No
strikethrough, no "Done" markers; that is what turns a list into an archive.
If draining empties the file, delete the file.

Expect arrears. Boxed sessions append and cannot tidy across projects, so a backlog
of resolved-looking lines is the system working, not rot.

## Close with the verdict: safe to clear?

End every run with one line — **Safe to clear: yes** or **Safe to clear: no** — because
that is the decision the user is actually about to make.

The question is not whether the work is finished. It is: **if this session vanished right
now, would anything have to be re-derived?** Capture above is what earns a yes, so the
verdict is a check on your own capture rather than a summary of the session.

Say **no**, and name the one thing, when something still lives only in context:

- A thread that passes the capture test and you have not written down yet. Write it — then
  the answer is yes. Do not report a no you could have fixed in the same breath.
- Work genuinely in flight: mid-edit, mid-review, a decision half-made, where the next step
  is in the conversation and not in any file. That is a **`handoff`**, not an open item —
  say so and name the skill, because `OPEN.md` is the wrong shape for it.
- A question you put to the user that is still unanswered and unfiled.

Say **yes** plainly when the trackers hold it all. One line, no hedging, and no recap of
what the session did — the reports above already said that.
