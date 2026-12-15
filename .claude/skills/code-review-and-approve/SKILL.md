---
name: code-review-and-approve
description: >-
  Review a pull/merge request with the built-in /code-review skill and carry it all the way through — post critical and major findings as inline comments and every minor and nit together in one general comment, then approve it when only minor and nit findings remain. Use whenever the user asks to review a PR or MR "and post", "and approve", "review and sign off", "do the review on !123 / #45 / PR 678", or invokes /code-review-and-approve — on GitHub, GitLab or Azure DevOps. Prefer this over bare /code-review whenever the target is a PR/MR the user wants feedback left on, rather than a local diff they only want to read.
---

# Code review and approve

Bare `/code-review` stops once it has listed its findings. The user then has to come back every time and
say the same thing: post them, respect the severity, approve if nothing serious. This skill is that
follow-through, done without asking.

Invoking this skill **is** the authorization to comment on and approve the target PR/MR. Don't stop to
confirm the post or the approval — the point of the skill is that the user doesn't have to. Do stop if
something below says to (wrong target, head moved, self-authored, or a review that didn't see this
PR's diff).

## Arguments

`/code-review-and-approve <target> [effort] [--max-findings <n|all>] [--dry-run]`

- `<target>` — PR/MR number, URL, or branch. Omitted: the PR/MR open for the current branch. If there is
  none, there's nothing to post to — say so and stop rather than reviewing a local diff.
- `effort` and `--max-findings` pass straight through to `/code-review`.
- `--dry-run` — do everything except write to the platform: print the comments and the verdict that
  would be posted. Use it to try the skill out on a real PR without side effects.

## Steps

### 1. Resolve the target and platform

Work out the platform from the target URL or `git remote get-url origin`: `github.com` → GitHub (`gh`),
a GitLab host → GitLab (`glab`), `dev.azure.com` / `visualstudio.com` → Azure DevOps (`az repos`).

Fetch the PR/MR metadata and record four things before reviewing: its **head commit SHA**, its
**target branch**, its **author**, and the **current user**. The exact commands are in
`references/platforms.md` — read the section for the platform you're on.

Also record where the working tree is: `git rev-parse HEAD` and `git branch --show-current`.

### 1b. Fetch the base and check the file list

The built-in review diffs against whatever `origin/<target>` the local clone has. A stale one makes it
review files the PR never touched, and this skill would post those findings and could approve.

1. Fetch the target branch and the PR/MR head from the platform remote, without checking anything
   out (command per platform in `references/platforms.md`).
2. Get the PR/MR's changed files from the platform (same file). Call this the **PR file list**.
3. Compare it with `git diff --name-only --no-renames origin/<target>...<head SHA>`.

If the two lists differ, **stop before reviewing**: post nothing, approve nothing, and report both
lists. Something is wrong with the clone (a failed fetch, a fork remote), and no review of it can be
trusted.

### 2. Run the review

Invoke the `code-review` skill with the target and any pass-through arguments. **Don't pass `--comment`
or `--fix`**: this skill does the posting itself, so it can label severity and work on all three
platforms (`--comment` only knows GitHub-style inline comments and carries no severity).

If the review runs in the background and returns only an agent name, wait for its completion
notification; don't start a second review.

### 2b. Check the review saw this PR's diff

A finding on a file outside the PR file list is normal: the review reports callers a change breaks,
project-rules files, siblings the PR forgot to update, missing tests. That alone proves nothing. Stop
only on evidence that the review saw a different diff:

1. **Stated range.** If the review output names the range it diffed, compare it with
   `origin/<target>...<head SHA>`, resolving both ends with `git rev-parse` first: a stated
   `origin/master...FETCH_HEAD` matches when `FETCH_HEAD` is the head SHA. A different range is a
   wrong diff.
2. **Likely wrong ranges.** For each off-list file, check whether it is in
   `git diff --name-only origin/<target>...HEAD` (the local checkout) or `git diff --name-only HEAD`
   (the working tree). A hit means the review probably diffed one of those instead.

On either, **stop**: post nothing and approve nothing, `--dry-run` included, and report what failed.
Don't drop the suspect findings and post the rest — a review of the wrong diff can also have missed
bugs in the right one.

Otherwise every off-list finding is a **context finding**; step 5 says how it is posted.

Then compare `HEAD` and the branch with what step 1 recorded. The review is not supposed to move
them, but it has been seen running `git checkout FETCH_HEAD`. If either changed, don't restore
anything yourself; say so in the report, with the command to get back (`git switch <branch>`, or
`git checkout <sha>` if there was no branch).

### 3. Assign severity

Give every finding exactly one severity. If the review already stated one, keep it; otherwise classify:

| Severity  | Meaning | Blocks approval |
|-----------|---------|-----------------|
| `critical` | Will break: crash, data loss or corruption, security hole, build/deploy failure, on a path that will run. | yes |
| `major`   | A real bug on a plausible path, or a behavior change the PR didn't intend. Should be fixed before merge. | yes |
| `minor`   | Real but low impact: an unlikely edge case, an inefficiency off the hot path, a missing check whose failure is benign. | no |
| `nit`     | No behavior change: naming, style, a simplification, reuse of an existing helper. | no |

Category is a hint, not the answer: `correctness` findings usually land in critical/major, and
`simplification`/`reuse`/`efficiency` in minor/nit — but a "simplification" that is actually a latent bug
is a bug, and a "correctness" finding on unreachable code is minor.

A finding the review marked as unconfirmed (`PLAUSIBLE`) keeps the severity it would have *if real*, and
gets "unverified" in its comment. Approving a change you suspect is broken is the worse mistake; a human
can dismiss a false alarm in seconds.

### 4. Decide the verdict

- **Approve** — zero `critical` and zero `major` findings (zero findings at all also approves).
- **Comment only** — anything else. Don't cast a negative vote ("request changes" / "waiting for author");
  the user didn't ask for one, and it is harder to undo socially than a comment.

Downgrade an approve to comment-only, and say why in the summary, when:

- the PR/MR **author is the current user** — self-approval is either refused by the platform or
  meaningless;
- the **head SHA has moved** since step 1 — you reviewed code that is no longer the code being merged.
  Re-check it right before approving.

### 5. Post

Skip any finding already posted by an earlier run: look for the marker `<!-- code-review-and-approve -->` in
the existing comments on that file and line with the same summary — or, for a minor/nit, a line in an
earlier summary comment with the same `path:line` and summary. Re-running the skill after a push
should add only what's new, not duplicate everything.

Only `critical` and `major` findings get inline comments. Minor and nit findings never go inline — they
all go in the one summary comment, so the diff carries only what needs fixing before merge.

**One inline comment per critical or major finding**, on `path:line` when that line is inside a hunk of
the PR diff. When it isn't — or the platform rejects the inline position — fold it into the summary
comment as `path:line` instead. Never drop a finding because its position didn't work.

**Context findings** (step 2b) never go inline, whatever their severity. They go in the summary
comment tagged `(context)`, and they count toward the severity totals and the verdict like any other
finding: a caller the PR breaks blocks approval even though its file isn't in the PR.

Inline comment body:

```
**<severity>**<, unverified if PLAUSIBLE> — <one-sentence summary>

<failure scenario: concrete input/state → wrong result>

<!-- code-review-and-approve -->
```

**One summary comment** on the PR/MR, as a general (non-inline) comment:

```
**Review: <approved | not approved>** — <n> critical, <n> major, <n> minor, <n> nit

<if not approved: one line naming what blocks it>
<if downgraded: one line saying why (self-authored / head moved)>

<critical/major findings that couldn't go inline, as `path:line` — **severity**<, (context)> — summary>

<if any minor or nit:>
**Minor and nits**
- `path:line` — **<minor | nit>**<, (context)><, unverified> — <summary>. <failure scenario, if it adds anything>

<!-- code-review-and-approve -->
```

List minors before nits. Omit the **Minor and nits** section when there are none.

Then cast the approval if the verdict is approve. On GitHub the summary, inline comments and approval
go in a single review; on GitLab and Azure DevOps they are separate calls — see `references/platforms.md`.

### 6. Report back

Tell the user in a few lines: verdict, counts per severity, the PR/MR URL, and anything that didn't go to
plan (inline position rejected, approval downgraded and why, a call that failed, a moved `HEAD`). If a
platform call failed, show its error; don't claim the review was posted when part of it wasn't.

After a stop in step 1b or 2b, say which check failed and show the evidence: the two file lists (1b),
the stated and expected ranges, or the off-list files and the range each turned up in (2b). Make clear
that nothing was posted or approved.

Otherwise mention how many findings were context, so a reader isn't surprised by `(context)` tags.
