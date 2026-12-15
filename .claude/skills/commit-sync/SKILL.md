---
name: commit-sync
description: When you need to commit and push current changes, with sync checks to keep documentation up to date.
---

# Commit-sync

Commit and push the current changes. Follow these steps exactly:

1. Run `git status` and `git diff` (staged + unstaged) to understand all changes.
2. **Sync check** — Review the changes and determine if any affect project structure, workflow, sub-projects, or technical standards. If so, verify that `CLAUDE.md`, `standards/`, and any relevant sub-project `CLAUDE.md` files are updated to reflect the changes. Fix any drift before proceeding.
3. Run `git log --oneline -5` to match the repository's commit message style.
4. Stage all relevant changed files (do NOT stage files that likely contain secrets like .env, credentials, etc.).
5. Write a concise commit message that summarizes **what changed and why**. Focus on the "why", not just listing files. End the message with whatever attribution trailer is in effect for this session — the harness supplies a `Co-Authored-By: <model> <noreply@anthropic.com>` line, and a project or user instruction may override it. Use that line verbatim; never hardcode a model name here. If no attribution line is in effect, omit the trailer.
6. Commit and push to the current branch.
7. Output the commit hash and a one-line summary when done.

If there are no changes to commit, say so and stop.
