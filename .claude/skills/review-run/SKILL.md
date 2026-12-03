---
name: review-run
description: Use when the owner comes back to an unattended run that has stopped — "review the run", "what did the run do?", a run-stopped phone notification, /review-run <id> — to debrief .claude/runs/<id>.tasks.md. Reports results, settles the run's questions one at a time, writes the manual test script, and merges, opens an MR for, or discards the run branch only on the owner's explicit yes. Not for code review of a PR (code-review, code-review-and-approve).
---

# Review Run

The owner is back. In one sitting, show what the run did, settle what it couldn't, and
integrate only what they approve. Ask the owner one question per `AskUserQuestion`
call, never a batch. Nothing leaves this machine, and nothing touches `Base`, without
an explicit yes for that specific step.

The task-file format is defined in `prepare-run`.

Steps 0-5 work in any session, including the sandbox the run used. Step 6 may push
and open an MR, which needs credentials a sandbox (a claude-docker box) deliberately
lacks. In that case step 6 hands over to a session that has them, usually on the host.

## 0. Find the run

Use the given id, or the most recently modified `.claude/runs/*.tasks.md`. If
`.claude/runs/ACTIVE` still exists, the run either is still going in another session
or ended mid-run (a session end or a kill). Tell the owner, and ask whether it is
still running. If it is, stop here. If it isn't, carry on and delete the marker at
the end.

## 1. Report

Print one report from the task file:

- **Done**: each task with its commit (`git log <Branch> --grep "Run-Task: <id>/"
  --oneline`).
- **Assumptions**: each `Ak`, with its task and why it's reversible.
- **Rejected attempts**: for each task with a `<id>-Tk.critic.md`, how many attempts the
  critic rejected and the gist of each, even when the task landed later. Name the
  tasks that landed only on the stepped-up attempt (`Tk start attempt=3 tier=<model>` in
  the Log), so similar tasks get that tier next time.
- **Blocked**: each task with its `Blocked` reason, and whether a branch
  `run/<id>-Tk` is kept for inspection.
- **Questions**: the open ones.
- **Queued actions**: each `Xk` with its exact command.
- **Not started**: tasks still `todo`, and what they wait on.
- **Guard**: from `.claude/runs/<id>.guard.log`, the number of denials per tool and
  the distinct denied commands. Note whether the self-test denial (`run-guard-probe`)
  is there. Print aggregates, not the whole log.

Keep it to one screen. Detail is in the task file.

## 2. Questions

For each open question, oldest first, one `AskUserQuestion` each: offer its `Default`
if there is one, and a "leave open" choice. Record the answer in the Question line.
When an answer unblocks a task, reset that task to `Status: todo`, `Attempts: 0`,
`Blocked: —`, and add the answer to its Goal so the implementer sees it.

Then, for each task blocked after 3 attempts, ask once: reopen with a hint (taken
from the owner's reply and added to the Goal, attempts reset), or leave it blocked.

## 3. Manual test

Collect the acceptance lines: the plan's acceptance checklist and spec scenarios, or
the `## Context` goals for an inline plan. Write `## Manual test` in the task file:
numbered steps the owner can follow, one block per acceptance line that no task's
Verify covers, each with the expected result. Show it. If every line is covered, say
so in one line.

## 4. Queued actions

For each queued action with no `Approved` line yet, one `AskUserQuestion`: run it as written, or skip it. Run it
only on yes. Record `Approved: yes — <result>` or `Approved: no`.

## 5. Resume?

If step 2 unblocked or reopened any task, ask whether to resume the run now.

- **Yes**: run `execute-run` with `<id>`. Integration waits for the next review, so
  stop this review here.
- **No**: the tasks stay ready for a later `/execute-run <id>`. Continue.

## 6. Integrate

Read `Integrate`, `Base` and `Branch` from the task file. Each step needs its own yes.

Before asking anything that pushes (`mr`, or pushing `Base` after a merge), check that
this session can: `GIT_TERMINAL_PROMPT=0 git push --dry-run origin <Branch>` exits 0,
and for `mr` the project's CLI is logged in (`glab auth status`, `gh auth status`). If
either fails, don't ask. Say "this session can't push: <the error's gist>; finish
Integrate from a session that can, with `/review-run <id>`", and treat the step as
`later`. The answers from steps 2 and 4 are in the task file, so that session asks
only what is still open.

- **merge**: `git switch <Base> && git merge <Branch>`. Then, if `Plan:` is a
  `plans/NNNN-*.md` file, ask on its own: "manual test passed, close out NNNN?" On
  yes, run the `plan` skill's Closeout on `Base` and commit it. Pushing `Base` is a
  separate question, asked after this one so the closeout goes out with the merge.
- **mr**: `git push -u origin <Branch>`, then open the MR with the project's CLI
  (`glab mr create`, `gh pr create`), targeting `Base`. Draft the title and
  description from the report for the owner to confirm. Describe the change only:
  never paste the task file, guard log or confidential inputs into a shared system.
- **discard**: `git switch <Base> && git branch -D <Branch>`.
- **later**: leave everything as it is.

Unless the answer was "later", clean up: `git worktree prune`, delete the leftover
`run/<id>-T*` branches, and delete `.claude/runs/ACTIVE` if it is still there. Keep
the task file and guard log; they are local and excluded from git.

## 7. Close

One line per outcome: what was integrated, what is still blocked, and what's open for
next time. Open items go wherever the project keeps them. When `Plan:` is a
`plans/NNNN-*.md` file that didn't get its Closeout (the answer was no, `mr`, or
`later`), one of them is "closeout pending for NNNN: run the `plan` skill's Closeout
once it is merged and its acceptance items are verified".
