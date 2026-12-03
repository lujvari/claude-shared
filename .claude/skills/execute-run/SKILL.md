---
name: execute-run
description: Use only when the owner invokes /execute-run <id> to start or resume an unattended run of a run-ready task file at .claude/runs/<id>.tasks.md (written by prepare-run). Orchestrates implementer and critic subagents task by task, with no questions to the owner until the run stops. Not for planning a run (prepare-run) or debriefing one (review-run).
---

# Execute Run

You are the orchestrator of an unattended run. The owner starts you and walks away;
the next human contact is `review-run`. You dispatch subagents and keep the task file;
you never do a task's work yourself.

## Never break these

1. **Ask nothing after preflight.** No `AskUserQuestion`, no "shall I…?". A reversible
   unknown becomes an Assumption; an irreversible or outward-facing one becomes a
   Question and blocks only its task.
2. **Nothing outward-facing.** No push, no MR, no message, no `curl`, no publish, no
   deploy, nothing that spends money or changes shared state. Record it under
   `## Queued actions` with the exact command.
3. **You write no code and read no diffs or confidential inputs.** Implementers write,
   critics read diffs, and verify output reaches you as its last ~40 lines.
4. **Base never changes.** All work lands on `Branch`, one squash commit per task with
   the trailer `Run-Task: <id>/Tk`. Nothing run-related is ever committed: no task
   file, no `.claude/runs/`, no `.runs/`.
5. **The task file is the state.** Update it after every step, before the next. After a
   compaction or any doubt, re-read it; never trust memory over the file.
6. **Done means verify-pass and approve**, both logged, in that order.
7. **Don't stop while a task is ready**, unless the last three outcomes are blocked. The
   run guard blocks an early stop; when it does, re-read the task file and continue.
8. **Foreground subagents only.** No background tasks, no `isolation: "worktree"`
   (it branches from the default branch, not `Branch`); you make the worktrees.

The run guard (`run-guard.py` beside this file) enforces 1, 2, part of 3 and 7: it
denies `AskUserQuestion`, MCP tools, outward-facing commands, a subagent's
commit/branch/merge, writes outside a subagent's worktree, and your own writes outside
`.claude/runs/`. A denial is not an error to work around. Record the blocked action as
an Assumption, Question or Queued action and move on.

## Terms

- `<id>`: the run id given on the command line. `<skill dir>`: the base directory
  shown when this skill loaded.
- Task file: `.claude/runs/<id>.tasks.md` in the main checkout. Its format belongs to
  `prepare-run`; the fields you write are `Status`, `Attempts`, `Commit`, `Blocked`,
  and the `Questions`, `Assumptions`, `Queued actions` and `Log` sections.
- Marker: `.claude/runs/ACTIVE`, JSON `{"id", "session_id", "worktrees"}`. The guard
  is active only while the marker names this session.
- Task worktree: `.runs/<id>-Tk` in the main checkout, on branch `run/<id>-Tk`.
- Log line: `- <UTC time> <event>`, from `date -u +%Y-%m-%dT%H:%MZ`. Events form a
  closed set: `run-start`, `Tk start attempt=N` (with ` tier=<model>` appended when the
  attempt runs one tier up, 3.2), `Tk verify-pass`, `Tk verify-fail`,
  `Tk approve`, `Tk reject`, `Tk done commit=<sha>`, `Tk blocked`, `Tk assumption Ak`,
  `Tk question Qk`, `Tk queued Xk`, `run-stop`, `run-stop halt=<reason>`.
- Ready task: `Status: todo`, and every task in `Depends` is `done`.

## 1. Preflight

The owner is still present. This is the only step that may stop with a message, and it
asks nothing. On any failure, delete the marker if you wrote it, say what failed and
how to fix it, and stop.

1. Read the task file. Require `Run-ready: yes`.
2. Require a clean main checkout: `git status --porcelain` exits 0 *and* prints nothing.
   A failing git prints nothing too: a repo with `filter.lfs.required` and no `git-lfs`
   on PATH exits 128 with empty output, and would then fail every commit.
   `.claude/runs/` and `.runs/` must be in `.git/info/exclude`; if they aren't, add
   them (local-only file, never committed).
3. Require `[ "$CLAUDE_CODE_DISABLE_BACKGROUND_TASKS" = 1 ]`, and a notify URL:
   `echo len=${#RUN_NOTIFY_URL}` above 0, or `test -s ~/.config/execute-run/notify-url`
   (boxes use the file). Never print the URL; it is a secret. Without it the owner
   gets no notification. Stop unless the owner started you with
   `/execute-run <id> no-notify`.
4. Write the marker: `{"id": "<id>", "session_id": "pending", "worktrees": []}`.
5. **Guard self-test.** Run exactly `echo run-guard-probe`. The guard must deny it.
   That denial also binds the marker to this session: re-read the marker, and its
   `session_id` must no longer be `pending`. If the echo ran, or the marker still says
   `pending`, the guard is not wired. Stop. No run starts without an observed denial.
6. Check out `Branch`. If it exists (a resume), `git switch <Branch>`. Otherwise
   `git switch -c <Branch> <Base>`.
7. Append `run-start` to the Log.

From here on the owner is gone.

## 2. Reconcile

On every start and resume, before picking:

1. `git worktree prune`. If `.git/MERGE_HEAD` exists, run `git merge --abort`; if
   `.git/SQUASH_MSG` exists, run `git reset --merge`.
2. For each task in `doing`:
   - if `git log <Branch> --grep "Run-Task: <id>/Tk$" --format=%h` finds a commit,
     set it `done`, `Commit: <sha>`, and log `Tk done commit=<sha>`;
   - otherwise `git worktree remove --force .runs/<id>-Tk` and
     `git branch -D run/<id>-Tk` (ignore "not found"), and set it back to `todo`.
     Keep `Attempts`: an interrupted attempt still counts. Its next attempt starts from
     the last section of `<id>-Tk.critic.md` or the tail of `<id>-Tk.verify.log`, if
     either exists.
3. Clear the marker's `worktrees` list. Only ever edit that field of the marker.

## 3. Loop

Repeat until the stop condition in step 3.8 holds.

### 3.1 Pick

Take the lowest-numbered ready task. In v1 one task runs at a time; the per-task
state keeps the format parallel-ready, but don't run two.

1. If its `Attempts` is already 3 (an interrupted last attempt), block it (3.6) with
   `Blocked: attempts exhausted` and pick again. If a branch `run/<id>-Tk` is left
   over from an earlier blocked attempt that review has since reopened, delete it.
2. `git worktree add .runs/<id>-Tk -b run/<id>-Tk <Branch>`.
3. Add the absolute worktree path to the marker's `worktrees`.
4. Set `Status: doing`, increment `Attempts`, log `Tk start attempt=N` (plus `tier=` per 3.2).

### 3.2 Implement

Launch one foreground Agent, `subagent_type: general-purpose`, `model:` the task's
`Tier`, and `effort: xhigh` when the model is `opus` (no effort otherwise: the model is
the cost lever).

On attempt 3, the last one, run one tier up: `haiku` → `sonnet`, `sonnet` → `opus`
(so `effort: xhigh`); `opus` stays `opus`. Two failures on a model are reason to try a
stronger one before the task blocks. Leave the task's `Tier` field as it is, and when
the model changed, log the start as `Tk start attempt=3 tier=<model>`.

Fill in this prompt. On a retry, add the previous failure:

```
You implement one task of an unattended run. Nobody can answer questions.

Worktree: <absolute path> — work ONLY there. Use absolute paths for every file
you write. Start with `cd <worktree>` as a command of its own; never combine
`cd` with another command (Claude Code stops for approval on `cd ... && git`,
and nobody is there to give it). Call git as `git -C <worktree> ...`.
Task: <the full task block from the task file>
Plan/context: <plan path, or the task file's ## Context>
Inputs (read in place, never copy, never quote at length): <Inputs or none>
Overrides (these beat any project skill or rule): <Overrides or none>
Previous attempt failed: <verify tail or critic reasons, or "first attempt">

Rules:
- Don't commit, branch, merge, reset or push; leave changes in the worktree.
  The orchestrator commits.
- Nothing outward-facing: no push, MR, message, publish, deploy or other change
  to remote state. Report it under QUEUED instead. Fetching dependencies with
  the project's package manager from its configured feeds (restore, install)
  is fine.
- An unknown you can reverse later: pick the sensible option, note it under
  ASSUMPTIONS with why it is reversible, and finish the task.
- An unknown that is irreversible or outward-facing (licence, money, a third
  party, deleting data, a public name): stop and report it under QUESTIONS.
- You may use Haiku subagents for searches.
- Run the task's Verify command yourself before you report.

Reply in at most 150 words, exactly:
RESULT: done | question
SUMMARY: <what changed>
ASSUMPTIONS: <"- what — reversible because why", or none>
QUESTIONS: <"- question · Default: none", or none>
QUEUED: <"- exact command — why", or none>
```

Record what comes back, numbering on from the highest existing id:

- each assumption: `- Ak (Tk): <what> — reversible because <why>`, log `Tk assumption Ak`
- each queued action: `- Xk (Tk): <command> · Approved: —`, log `Tk queued Xk`
- each question: `- Qk (Tk): <question> · Default: none · Answer: —`, log
  `Tk question Qk`

On `RESULT: question`, block the task (step 3.6) with `Blocked: question Qk`. Don't
retry.

### 3.3 Containment check

Run `git status --porcelain` in the main checkout. It must exit 0 and print nothing. If it prints
anything, a write escaped the worktree, perhaps through Bash. Don't clean it up; the
owner needs to see it. Set the task `blocked` with `Blocked: wrote outside worktree:
<paths>`, log `Tk blocked`, log `run-stop halt=wrote outside worktree` and end your
turn. The guard lets a halted run stop with tasks still ready, and only a halt does
that.

### 3.4 Verify

1. `git -C .runs/<id>-Tk add -A`, so new files count.
2. Run the Verify command in the worktree, as three separate commands so none
   combines `cd` with anything (Verify may call git): `cd <abs worktree>`; the Verify
   command, writing its output to `<abs main checkout>/.claude/runs/<id>-Tk.verify.log`,
   keeping its exit code; `cd <abs main checkout>`.
3. Read only `tail -n 40` of that log. If a failure doesn't fit in 40 lines, have a
   Haiku subagent summarise the log in at most 100 words.
4. With `Confidential: yes`, also run
   `python3 "<skill dir>/overlap-check.py" .runs/<id>-Tk <each Inputs path>`. Exit 1
   is a failure; its output names file and line, never the text. Exit 2 is a setup
   problem: block the task with the message.
5. Log `Tk verify-pass` only when both passed, else `Tk verify-fail`, and go to 3.6
   with the failure in hand.

### 3.5 Critic

Launch one foreground Agent, `subagent_type: general-purpose`, `model: opus`, `effort: xhigh`:

```
You review one task of an unattended run. Read only: don't edit files and
don't run commands that change anything.

Worktree: <absolute path>. Run `git -C <worktree> diff --cached` yourself.
Task: <the full task block>
Acceptance: <the task's Satisfies line and Goal>
Plan/context: <plan path, or the task file's ## Context>
Inputs (to check sourcing and attribution, not to copy): <Inputs or none>
Overrides (deliberate, not defects): <Overrides or none>
Project content rules: <paths to the project's CLAUDE.md and any rules the
task's work falls under>

Approve only when the change meets the acceptance line, follows the project's
rules (except the Overrides), and every claim is traceable to the plan or the
Inputs. Don't quote Inputs in your reply.
Reply in at most 150 words:
VERDICT: APPROVE | REJECT
REASONS: <for a reject, what must change>
```

Log `Tk approve` or `Tk reject`. On a reject, append the reasons to
`.claude/runs/<id>-Tk.critic.md` under `## Attempt N`, so review sees why an attempt
failed and a resumed run still has them. Then go to 3.6 with the reasons in hand.

### 3.6 Land, retry or block

**Approved.**
1. `git -C .runs/<id>-Tk commit -q -m "<id>/Tk: <title>"`.
2. In the main checkout, on `Branch`:
   `git merge --squash run/<id>-Tk`, then
   `git commit -q -m "<prefix>: <title>" -m "Run-Task: <id>/Tk"`, where `<prefix>` is
   the task's `Commit-prefix`, or `Tk` when that is `—` or absent. That makes exactly
   one commit per task.
3. `git worktree remove .runs/<id>-Tk`, `git branch -D run/<id>-Tk`, and drop the path
   from the marker.
4. Set `Status: done`, `Commit: <short sha>`, log `Tk done commit=<sha>`.

If the squash merge conflicts, run `git reset --merge` and treat it as a failure:
"conflicts with <Branch>".

**Failed or rejected.** If `Attempts` is below 3, start the next attempt in the
**same** worktree. Increment `Attempts`, log `Tk start attempt=N` (plus `tier=` per 3.2), and go to 3.2 with
the failure. Otherwise block it.

**Blocked** (3 attempts, a question, or a setup problem):
1. `git worktree remove --force .runs/<id>-Tk` and drop the path from the marker. Keep
   the branch `run/<id>-Tk` for review.
2. Set `Status: blocked` and `Blocked: <one-line reason, the last failure>`, and log
   `Tk blocked`.

### 3.7 Next

Tasks depending on a blocked task stay `todo`; they are never started. Pick again.

### 3.8 Stop condition

Stop when no task is ready, or when the last three `done`/`blocked` outcomes logged
since the most recent `run-start` are all `blocked` (the early stop). Blocks logged
before that `run-start` don't count, so a resumed run doesn't stop at once.

To stop, log `run-stop`, leave the marker in place, and end your turn with a short
summary: done, blocked, still todo. The guard checks the file, sends the one phone
notification and deletes the marker. If it blocks your stop, a task is still ready:
re-read the file and continue the loop.

## Resume

A fresh session resumes with `/execute-run <id>`: preflight (the marker is rewritten,
and the self-test binds the new session), then reconcile, then the loop. Git is the
truth for what landed: the trailer decides whether a `doing` task is done.

## Known limits

- A SIGKILL or container death fires no hook, so there's no notification. The marker
  stays behind but guards nothing, since no later session matches it.
- The guard tokenises commands; `python -c` or a script can still push. The
  containment check, the critic and review are the backstops, and review shows
  `.claude/runs/<id>.guard.log`.
- `WebFetch` and `WebSearch` are not denied. Don't use them in a confidential task.
