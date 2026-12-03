---
name: plan
description: When you need to create an implementation plan for an existing spec, describing the technical approach, file changes, and acceptance criteria — or to close out a finished plan.
---

# Implementation Planner

You are creating an implementation plan for an existing spec. Implementation plans describe the technical approach — which files to change, what patterns to use, library choices, and how to verify the work. When the work is finished, this skill's Closeout marks the plan and its spec done and updates `specs/CURRENT.md`.

Work through these steps in order. If a step does not fit the project (a folder it reads is missing, say), say so in one line and move on.

## Step 1 — Read the Spec

The user provides a spec number (e.g., `0002`) or a keyword. Find and read the matching file in `specs/`. If `specs/CURRENT.md` exists, read its lines for the behavior the spec changes, so the plan starts from what is there now.

If no matching spec is found, tell the user and suggest they create one first. A change with no behavior impact (task Step 3b) has no spec: skip this step and plan from the task description.

## Step 2 — Read Technical Standards

Read all files in `standards/` to understand project-wide technical rules and constraints.

Read the relevant sub-project `CLAUDE.md` file(s) for sub-project-specific rules.

## Step 3 — Explore the Codebase

Examine relevant files, existing patterns, and dependencies. Understand what already exists and what needs to change.

## Step 4 — Classify Effort

Based on your exploration, classify the effort level:

- **simple**: Small, well-scoped change. One file or a few lines. No architectural decisions needed.
- **medium**: Changes across a few files or introduces a small new pattern. Approach is mostly clear.
- **big**: Significant new functionality, architectural changes, or cross-cutting concerns.

## Step 5 — Write the Plan

Find the plan number. It **matches the spec number** from Step 1. A plan with no spec takes a fresh number using the shared rule: `max(highest in specs/, highest in plans/) + 1`. Check **both** directories — numbering is shared, and `ls plans/` alone can miss a number a spec already claimed (and vice versa). Also grep history for in-flight claims: `git log --oneline | grep -E '^[0-9a-f]+ [0-9]{4}:'`. Create `plans/NNNN-kebab-case-title.md` using this format:

```markdown
# Plan NNNN — Title

**Spec:** specs/NNNN-title.md
**Effort:** simple | medium | big
**Status:** draft

## Approach

<High-level technical strategy. Which patterns, key decisions, trade-offs.
 Reference standards from standards/ where relevant.>

## Changes

- `path/to/file.py` — <what changes and why>
- `path/to/new-file.py` — <new file, purpose>

## Dependencies

<Libraries to add, services to configure, environment variables needed.
 Omit this section if there are no new dependencies.>

## Acceptance Checklist

- [ ] REQ-1: <how to verify>
- [ ] REQ-2, REQ-3: <how to verify>
  <continuation lines are indented>
- [ ] Tests pass
```

For a plan with no spec, the Spec line reads `**Spec:** none`.

### Status

The Status line holds exactly one word and nothing after it, from the same four as the spec skill:

- `draft` — being written or rewritten.
- `approved` — shown to the user at Step 6 with nothing left for them to decide, or the user said yes.
- `done` — closed out. Only Closeout sets this.
- `dropped` — the user abandoned the change.

No versions, dates or progress notes on that line. Proof goes on the ticked acceptance item; history lives in git.

A Status that isn't exactly one word was written before this format: go by its leading word. `draft` or `approved` is open; `done`, `implemented`, `retired` or `dropped` is frozen; anything else, ask the user before touching the plan.

### Rules

- The plan number **must match** the spec number; a plan with no spec takes a fresh number and says `**Spec:** none`.
- Acceptance items are the lines `- [ ] …` under `## Acceptance Checklist`, with continuation lines indented. Put no checkboxes in any other section.
- An item that covers requirements starts with their ids (`REQ-1, REQ-2: …`). Every REQ in the spec starts at least one item.
- Include concrete file paths and specific changes.
- Reference standards and patterns from `standards/` and sub-project `CLAUDE.md` files.
- Never edit a `done` or `dropped` plan once that Status is committed. The one exception is a project's one-off migration to this format, which may rewrite the Status lines of frozen plans.

## Step 6 — Show and go on

Show the user the plan file path, the effort classification, and a brief summary of the approach, set Status to `approved`, and go on in the same turn (to the rigor gates and the code, when `task` runs this). The user reads it while you work and stops you if needed.

Stop instead only for a hard stop: a secret, a destructive or hard-to-reverse step, an outward-facing step (push, merge, publish, send, deploy) that no standing rule authorizes for this repo, or a decision only the user can make, with no sound default. For a plan that is usually an open choice between approaches with no sound default: name that one item and leave Status at `draft` until it is settled. An outward or destructive step stops when you reach it, not here.

If the user objects before the closeout commit, set Status back to `draft` and amend the plan. If they abandon the change, set it to `dropped`.

## Closeout

Run this once every acceptance item is verified or waived: at the end of `task`, after `review-run` merges a run built from this plan, or when the user asks to close out a plan finished by hand. If any item is neither, the plan isn't done: name the item and stop.

1. Tick each item and append its proof: ` — verified: <how>`, or ` — waived: <reason>` when the user agreed not to verify it.
2. Set the plan's Status to `done`. If `**Spec:**` names a spec, set its Status to `done` too.
3. Unless `**Spec:** none`, update `specs/CURRENT.md`, the project's one current-behavior doc:
   - Lines read `- <present-tense behavior> (NNNN[, NNNN…])`, grouped under `## <capability>` headings.
   - New behavior: add a line citing this spec. Changed behavior: rewrite the line and append this spec's number to its list. Removed behavior: delete the line.
   - If the file doesn't exist, create it. When another spec in the project is already frozen, its first line is the scope note: `Covers specs closed out since this file was created; for older behavior read the numbered specs.`
   - Nothing else goes in it: no dates, history, status or reasoning.
4. From the project root, run `python3 "<skill dir>/spec-check.py" NNNN` (`python` on Windows), where `<skill dir>` is the base directory shown when this skill loaded. A `[tests]` finding means the checklist names a Python test that doesn't exist under that name: fix the name, or write the test. Fix every finding and re-run until it prints `0 findings`. If it exits 2 or isn't there, tell the user and check the format above by hand.
5. Commit the closeout, with the last change when that's possible. From that commit on, the plan and its spec are frozen.
