---
name: task
description: When you need to run the full development workflow for a task — from understanding through spec, plan, implementation, review, and shipping.
---

# Task Workflow

You are given a task. Work through these steps in order. If a step does not fit the project (a folder it reads is missing, say), say so in one line and move on.

Run the steps straight through, showing each result as you go; the user reads along and stops you if needed. Stop only for a hard stop: a secret, a destructive or hard-to-reverse step, an outward-facing step (push, merge, publish, send, deploy) that no standing rule authorizes for this repo, or a decision only the user can make, with no sound default.

## Step 1 — Understand

Read the task description. Explore the codebase to understand what the task involves — look at relevant files, existing patterns, and dependencies.

## Step 2 — Behavior Check

Determine: **does this change affect observable application behavior?**

- **Yes** (new feature, changed behavior, new endpoint, altered user-facing response, etc.) → Proceed to Step 3a.
- **No** (pure refactor, internal cleanup, code style, dependency update with no behavior change) → Skip to Step 3b.

State your assessment and reasoning in one sentence.

## Step 3a — Create or Amend a Spec

Run the `spec` skill (same kit) for this behavior: its workflow and format are the source of truth, including its show-and-go-on step and its rule for when a spec is amended versus written new.

Then proceed to Step 4.

## Step 3b — Note Spec Skip

State that this change does not affect observable behavior, so no spec is needed. Proceed to Step 4.

## Step 4 — Create Implementation Plan

Run the `plan` skill (same kit): its workflow and format are the source of truth, including its show-and-go-on step. After Step 3b there is no spec; skip its spec lookup, plan from the task description instead, and write `**Spec:** none`.

## Step 5 — Apply Rigor Gates (pre-implementation)

Run the `rigor` skill against the spec and plan. This walks through gates 1–7 from `.claude/skills/rigor/SKILL.md`:

1. Verify-before-claim
2. Spec rigor
3. Plan completeness
4. Rewrite-not-patch detector
5. Self-audit pass (mandatory `Plan` subagent in critic mode)
6. External review (opt-in `/ultrareview` — mention to user, do not invoke)
7. Implementation-readiness assertion (pass/fail table)

Any gate failure blocks code until it is fixed as Gate 7 says; stop for the user only when the fix needs their decision.

## Step 6 — Implement

Implement the plan the user has already seen, in its order, whatever the effort class, following the `delegation` rule: multi-file steps go to a sonnet subagent, and you run each step's proof yourself. For a big change, say which step you are on as you go.

## Step 7 — Review

When implementation is complete:

1. Run the `simplify` skill on the changed code (rigor gate 8). Address findings or explicitly accept them.
2. Run the `plan` skill's Closeout: it ticks the acceptance items with their proof, sets the plan and spec to `done`, and updates `specs/CURRENT.md`. It comes after simplify, so the records freeze on the code that ships.
3. Give a short summary of what was done.

## Step 8 — Ship

Commit the changes with the `commit-sync` skill. Push only when a standing rule authorizes it for this repo (a personal repo's "push when done", say); otherwise commit, then ask before pushing.

## Step 9 — Self-reflect (rigor gate 9)

Ask: *"Did this task surface a recurring failure mode, repeated friction, or workflow gap worth a new skill, rule, or modification to existing flow?"*

- **Yes** → propose the change to the user. Do not implement unilaterally.
- **No** → state "no new pattern surfaced" and stop.
