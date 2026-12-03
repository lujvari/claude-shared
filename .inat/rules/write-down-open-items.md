---
name: write-down-open-items
description: Read when a blocker, deferred decision or unfinished work appears, and at session end — what earns an OPEN.md line, where the file goes, and how to keep it usable.
---

# Open items: write them down as they appear

An open thread that lives only in context is gone the moment a session is cleared, compacted or killed. Write it down when it appears, not in a wrap-up at the end, then keep working.

## What earns a line

One test: **would a cold session weeks from now have to re-derive this?** That means a blocker or dependency on somebody else, a decision deliberately deferred, work knowingly left unfinished, or a question asked of the user and not yet answered.

Apply the test from *your own* vantage, not the widest one. A session scoped to a single project mount cannot grep sibling projects or see a dev-root index, and usually has `OPEN.md` as its only persistence — so something trivially re-derivable from the dev root can be genuinely lost from inside a box. **Scoped and unsure: write it.** A dev-root session prunes what turns out not to have been needed; a boxed session skipping on the assumption that somebody else already knows is how a thread disappears.

Not items: the next step you're about to take this session; anything already finished, or a reminder it leaves behind (token expiry, renewal); something you noticed could be better that nobody asked about; and transient git state — unpushed commits and dirty trees are already in `git status` and need no note.

## When a project already tracks its own work

If the repo documents where open work goes, use that and do not add an `OPEN.md` — a project whose `PROCESS.md` sends defects to `BACKLOG.md` and session-scoped work to Tasks contradicts its own process with an `OPEN.md`. If an item fits nowhere in that scheme, extend the project's process rather than smuggling in a second file. `OPEN.md` is the default only where no convention is stated, which is most projects.

## Where the file goes

- **Solo repos** — the user's own projects, with no one else committing: **`OPEN.md` in the project root**, committed like any other file. No reviewer to bother.
- **Anything with other people on it** — any repo colleagues touch, including ones with no remote yet: **`.claude/OPEN.md`, never committed.** `.claude/` is often a *tracked* directory, so the file needs a local ignore. Add it once per clone to `.git/info/exclude` — not to `.gitignore`, which is itself a committed, shared file:

  ```bash
  grep -qxF '.claude/OPEN.md' .git/info/exclude || echo '.claude/OPEN.md' >> .git/info/exclude
  ```

- **Not a git repo at all** (a client code drop, unpacked customer code, the dev root itself): `OPEN.md` in the root of whatever is mounted. This wins over the shared branch above even for client or team work — that branch exists to keep the user's notes out of somebody else's git history, and a non-repo has none.
- **Unsure which it is?** Use `.claude/OPEN.md`. Guessing wrong that way costs a file in a slightly odd place; guessing wrong the other way puts session notes into somebody else's history.

Both locations sit inside the project mount, so they survive a session end and are reachable from a scoped container. Never park open items in the scratchpad or `/tmp` — that is precisely the storage that doesn't survive.

## Keeping it usable

- **Append on sight, edit in place.** One file per project, created on first use.
- **Progress narrows an item; it never annotates it.** When part of an item gets done, rewrite the item to what is still open. Never append "X done", "verified", "works", dated status lines or decision history. Those go to the spec or plan status, or to a decision record. A progress commit touches `OPEN.md` only to delete or shrink a line.
- **OPEN.md is not a decision record.** Scoring, reasoning and decision trails go to the project's spec/plan or `docs/decisions/`. Nothing else in the repo may cite `OPEN.md` as the place a decision is explained: resolved items get deleted, and the citation breaks with them.
- **On resolve: file the knowledge, then delete the line.** If the resolution taught something durable, move that half to where someone would actually look for it — the project's `CLAUDE.md`, a `docs/` page, or a comment at the code it constrains — and then delete the item outright. Never strike it through, never leave it marked **Done**; that is how the file stops being a list and becomes an archive nobody reads. If draining it empties the file, delete the file.
- **Each item has to be actionable cold**, weeks later, with no context: what is open, and what the next move is. "Fix caching" is not an item.
- Pruning is the dev-root session's job, on the `/triage` cleanup pass, one project per rotation. A boxed session appends and does not have to tidy.
- Tell the user in one line that you wrote it. Don't read the file back to them.
