---
name: prepare-run
description: >-
  Use when the owner wants to hand an agreed plan to an unattended run — "prepare a run", "make this run-ready", "set up an overnight run", /prepare-run — turning a plans/NNNN file or the plan agreed in the conversation into a run-ready task file at .claude/runs/<id>.tasks.md for execute-run. Attended: settles every open question with the owner first. Not for writing the plan itself (plan) or for running it (execute-run).
---

# Prepare Run

You turn an agreed plan into a task file that `execute-run` can finish without asking
anyone anything. The owner is present now and won't be during the run, so every
unknown is settled here or given a default. Ask the owner one question per
`AskUserQuestion` call, never a batch.

You own the task-file format below. `execute-run` and `review-run` depend on it, so
keep field names and section headings exact.

Prepare the run in the place it will execute, often a sandbox such as a claude-docker
box, because the setup check in step 7 checks that place. `execute-run` runs there too.
`review-run` can start there, but integrating through an MR needs push credentials,
which a sandbox may lack. It detects that and hands over.

## 1. Source

- A plan file (`plans/NNNN-*.md`): read it and its spec. `Plan:` is its path.
- No plan file: summarise the goal, constraints and decisions agreed in the
  conversation into `## Context`, then confirm the summary with the owner. `Plan:` is
  `inline, see Context`. A cold session must be able to work from `## Context` alone.

Pick a run id: short kebab-case, unique among `.claude/runs/*.tasks.md`, e.g.
`transcripts-1`.

## 2. Branches and integration

- `Base`: the project's default branch, unless the owner names another.
- `Branch`: follow the project's branch convention (its CLAUDE.md, CONTRIBUTING or
  recent branch names), e.g. `engagement/<slug>-run-<id>`. Fall back to `run/<id>`.
  Never `run/<id>-T<n>`; those names belong to the task worktrees.
- `Integrate`: `mr` when the project routes changes to `Base` through merge or pull
  requests (protected branch, "MR only"), otherwise `merge`.

## 3. Tasks

Split the work into tasks of one implementer pass each, roughly what one focused
subagent finishes in a single go. Give each task:

- **Satisfies**: the REQ ids or acceptance line it delivers.
- **Depends**: the tasks it needs done first, or `—`. Make every dependency explicit;
  never rely on order alone.
- **Tier**: `haiku` for mechanical edits, `sonnet` by default, `opus` for subtle work.
  Size it for the first attempt: execute-run runs the last of three attempts one tier
  up on its own.
- **Verify**: one shell command, run in the task's worktree, that exits 0 only when
  the task is done. A command that would already pass before the work starts is not
  a check.
  - With a test suite: name the tests the task must add or make pass, and run exactly
    those. Put the test names in the Goal so the critic can check that they really
    test it.
  - A docs or KB project: the project's build in strict mode, plus a guard such as
    `test -f <expected file>` or `! git diff --cached --name-only | grep -E '<forbidden>'`.
- **Inputs**: read-only paths outside the repo the task reads, or `—`.
- **Confidential**: `yes` when Inputs must not be copied into the repo (transcripts,
  customer data). execute-run then also runs a verbatim-overlap check.
- **Overrides**: see step 4.
- **Commit-prefix**: the subject prefix the project's commit convention asks for (a
  work-item id, say), or `—` to use the task id. execute-run commits as
  `<prefix>: <title>`.
- **Goal**: what done looks like, in 1–3 lines.

## 4. Overrides

For every project skill or rule a task relies on, look for steps an unattended run
can't do: creating a branch, committing, pushing, "stop and ask", "check with the
owner", interactive prompts. Write each one into that task's `Overrides`, e.g. "don't
branch or commit (log-session step 5); record unknowns as assumptions or questions".
The run guard denies a subagent's commit and branch anyway. The override saves the
implementer three failed attempts.

If no override can make a task safe, because it can't be done without the owner, the
plan isn't run-ready. Tell the owner which task and why, and split that task out or
leave it for later.

## 5. Questions

List every open question the tasks raise. For each, ask the owner one at a time:
answer it now, or state a default the run may use. Offer your recommended answer as the
first option, marked recommended, so the owner can settle it with one key; if no answer is
sound enough to recommend, say so in the question. Record it as
`- Qn (Tk): <question> · Default: <value | none> · Answer: <answer | —>`. A question
the owner explicitly leaves open (`Default: none`, `Answer: —`) blocks run-readiness.

## 6. Run-ready

Set `Run-ready: yes` only when every task has a Verify and every question has an answer
or a default. Otherwise leave `no` and **name the offender**:
"not run-ready: T4 has no Verify" or "not run-ready: Q2 has neither an answer nor a
default". Name every offender, not just the first.

## 7. Setup check

Check each item. Fix items 1 and 2 yourself without asking. Both are local and
uncommitted, and the owner shouldn't have to know the run's prerequisites. Then say in
one line what you changed. Items 3 and 4 you can only report:

1. `.git/info/exclude` lists `.claude/runs/` and `.runs/`. Never use `.gitignore`;
   it's a shared, committed file.
2. `.claude/settings.local.json` (uncommitted) carries the hooks and env from
   `settings.example.json` in the execute-run skill folder. Merge them into existing
   content rather than overwriting it. Pick the script path by where the skills live:
   - installed into the project (inat): `${CLAUDE_PROJECT_DIR}/.claude/skills/execute-run/run-guard.py`
   - copied to the user's skills (shared or client repos):
     `${HOME}/.claude/skills/execute-run/run-guard.py`
   Settings load at session start, so the run needs a fresh session after a change.
3. `python3` and `git` are on PATH where the run will happen, and `git status` exits 0
   there. A repo using Git LFS (`filter.lfs.required` in `git config -l`) also needs
   `git-lfs`; container images often lack it.
4. A notify URL (an ntfy topic URL) is in place: `echo len=${#RUN_NOTIFY_URL}`, or in a
   claude-docker box, whose launcher forwards no arbitrary env,
   `test -s ~/.config/execute-run/notify-url`. Never print the value; it is a secret,
   and the owner places it themselves. The file sits on the `claude-code-root` volume
   that every box shares, so it is placed once per machine, not per box or launch.
   If it's missing, say so. The run
   refuses to start without it unless invoked with `no-notify`.

Then tell the owner the start line, to run in a fresh session:
`claude --model sonnet --effort medium "/execute-run <id>"`. The orchestrator only
dispatches and records; implementers run on their task's tier and critics on opus.

## Task-file format

`.claude/runs/<id>.tasks.md` in the main checkout. It is local state and never
committed. Git records what landed; this file records everything else.

```markdown
# Run <id> — <title>

Plan: <path | inline, see Context>
Run-ready: no | yes · Base: <branch> · Branch: <run branch> · Integrate: merge | mr
Legend: status todo|doing|done|blocked; one squash commit per task, trailer
`Run-Task: <id>/Tk`; this file is local state, never committed.

## Context
<only without a plan file: goal, constraints, decisions made with the owner>

## Tasks

### T1 — <title>
- Status: todo
- Satisfies: <REQ-n | acceptance line>
- Depends: —
- Tier: sonnet
- Inputs: <read-only paths outside the repo, or —>
- Confidential: no
- Verify: `<command run in the task worktree; exit 0 only when done>`
- Overrides: <project rules this task must not follow unattended, or —>
- Commit-prefix: —
- Attempts: 0
- Commit: —
- Goal: <what done looks like, 1–3 lines>
- Blocked: —

## Questions
- Q1 (T4): <question> · Default: <none | value> · Answer: —

## Assumptions

## Queued actions

## Manual test

## Log
```

Rules for the format:

- Task ids are `T1`, `T2`, … in order. Headings are `### Tk — <title>`.
- `Depends` lists task ids separated by commas, or `—`.
- A missing `Commit-prefix` (task files older than the field) means `—`.
- State is per task; there's no "current task" field. That keeps the format ready for
  parallel runs.
- `Assumptions`, `Queued actions` and `Log` start empty; execute-run fills them.
  `Manual test` is written by review-run.
- Log lines are `- <UTC time> <event>`. Events form a closed set, listed in
  execute-run.
