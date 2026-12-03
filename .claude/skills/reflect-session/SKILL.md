---
name: reflect-session
description: At session closeout, identify recurring frictions, repeated mistakes, or workflow gaps from the just-finished session and propose new skills, rules, or process changes. Use at the end of a task, when invoked as /reflect-session, when another skill (e.g. rigor Gate 9) delegates here, when a Stop hook fires, or any time the user says "reflect on this session" / "what did we learn".
---

# Reflect on the session

Closeout reflection. The aim is to catch the next class of mistake before it costs a session, and codify guidance the user keeps re-deriving.

## The question

Ask, verbatim:

> *"Did this session surface a recurring failure mode, repeated friction, or workflow gap worth a new skill, rule, or modification to existing flow?"*

## What counts as a pattern

A *pattern* is something worth codifying. One-off slips are not patterns. Look for:

- A friction that happened **more than once** — this session, or this session plus a memory entry, or this session plus a feedback the user gave earlier.
- A **mistake that cost rework** — you went down a path, the user redirected, the cost was non-trivial.
- A **workflow gap** — a step the user expected to be automatic that you didn't do, or a tool you discovered mid-task that should have been the default.
- A **recurring guess** — you made an assumption without verifying, the user corrected, and the underlying check should be standard.

A pattern is *not*: a single typo, a single tool error, a single search miss. Err on the side of **fewer, better** proposals — the user has to live with what gets codified. Unsure whether a friction recurs? Check memory and recent reflections (`.claude/reflections/*.md`) before proposing. Still unsure: report "no new pattern surfaced". A clean miss is fine; a noisy false positive trains the user to ignore reflections.

## Output rules

Both outputs happen on every invocation, regardless of yes/no.

### 1. Chat output (always, brief)

One line. If yes:

> **Yes — proposal:** *<one sentence: what to change>* — *<one sentence: why it matters>*

If no:

> **No new pattern surfaced.**

If a proposal is made, **do not implement it**. The user decides. Acceptable responses from the user: *"yes, do it"*, *"save it to memory"*, *"not now"*, *"good catch but skip"*. Wait for confirmation.

### 2. File output (always)

Append to `.claude/reflections/<YYYY-MM-DD>-<slug>.md` in the current project. Create the directory if it doesn't exist.

**Slug rules:** kebab-case, ≤40 chars, derived from the session's main artifact in this order of preference:
1. Spec number (`spec-0042`)
2. Branch name (`feat-auth-refactor`)
3. Short summary of the first substantive user prompt (`add-stop-hook-for-reflect`)

**File format:**

```markdown
---
date: 2026-05-16
session_summary: <one sentence: what the session was about>
surfaced: true
---

## <HH:MM> — <one-line proposal title>

**Pattern:** <2–3 sentences describing the recurring friction or gap>

**Proposal:** <what to do: new skill / new rule / edit to existing skill / process change>

**Suggested home:** <kit + skill name, or rule file, or "memory entry", or "project CLAUDE.md">

**Evidence from this session:** <1–2 quoted user prompts or short tool-result snippets that show the friction>
```

When `surfaced: false`, the body is just:

```markdown
## <HH:MM> — No new pattern

Session: <one sentence>. Nothing recurring, nothing rework-causing.
```

"No new pattern surfaced" is itself a data point — keep the entry. An aggregator can count how many sessions surface vs. don't, find clusters of similar patterns, or notice when nothing's surfacing because reflection itself has stopped being useful.

### Idempotency

If `.claude/reflections/<today>-<slug>.md` already exists for this date+slug (e.g., multiple turns in the same session), **append a new `## <HH:MM> — ...` H2 section** rather than overwriting. The frontmatter stays from the first write; only the body grows.

If a different slug applies for a follow-on turn (the session pivoted), write a new file.

## When invoked from another skill

When `rigor` Gate 9 (or any future workflow) invokes this skill via `Skill`, the flow is the same — print the chat output, write the file, do not implement the proposal. The invoking skill should report the pass criterion as "reflect-session ran; output in `.claude/reflections/`".

## When invoked via Stop hook

When a Stop hook fires this skill automatically at session end:

- The `stop_hook_active` flag should already prevent loop-firing; trust it.
- Run the same logic — chat output (which the user sees on next interaction) plus file write.
- If the session was trivial (e.g., one user message asking a question, one answer, no tool use), it's almost always "No new pattern surfaced." Don't manufacture proposals to justify the hook firing.
