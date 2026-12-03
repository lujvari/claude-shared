---
name: spec
description: When you need to write a spec (REQ/SHALL requirements plus Given/When/Then scenarios) for one behavior change, or to amend one that is still open.
---

# Spec Writer

You are writing or amending a spec: the record of one change's intent, requirements, and observable behavior. Specs are deliberately free of technical decisions (no frameworks, libraries, file paths, or implementation patterns).

The format is "spec (REQ/SHALL + Given/When/Then)". It borrows OpenSpec's requirement style but none of its structure (no deltas, change folders, or archive), so don't call it OpenSpec.

A spec records a change; it is not the current truth. What the system does now lives in `specs/CURRENT.md`, which the plan skill's Closeout keeps up to date. Once a spec's `done` or `dropped` Status is committed it is frozen, and a later change to the same behavior gets a new number.

Work through these steps in order. If a step does not fit the project (a folder it reads is missing, say), say so in one line and move on.

## Step 1 — Understand the Request

Read the task description. Focus on understanding **what** the system should do and **why**, not **how** to build it.

If the request is vague or missing critical details about the desired behavior, ask the user for clarification. Do not ask about implementation details — those belong in the implementation plan, not here. Do not ask more than one round of questions.

## Step 2 — Check Existing Specs

Read `specs/CURRENT.md` first when it exists: it states what the system does now and which specs set each behavior. Then read the specs it cites for the behavior this change touches. If it opens with a scope note (older specs not folded in), or doesn't exist, also check the older specs in `specs/` for one that covers this behavior.

Decide by the covering spec's **Status**:

- `draft` or `approved` — open: **amend** it in place, with no version marker. If its Status line holds more than the word (e.g. `draft (v1)`), cut it to the word.
- `done` or `dropped` — frozen: **write a new spec**. Its Purpose names the behavior it changes and the spec numbers that set it (e.g. "Changes X, set by 0012").
- Not exactly one word (written before this format): go by its leading word. `draft` or `approved` is open; `done`, `implemented`, `retired` or `dropped` is frozen; anything else, ask the user before touching it.
- No covering spec: write a new one.

For a new spec, find the next available number (four-digit, sequential: `0001`, `0002`, ...). Numbering is **shared with `plans/`** — the next number is `max(highest in specs/, highest in plans/) + 1`. Check **both** directories, not just `specs/`: a plan with no spec (`**Spec:** none`) claims a number with no matching spec file, so `ls specs/` alone can collide. Also grep recent history for numbers claimed by in-flight or parallel work whose files aren't on disk yet: `git log --oneline | grep -E '^[0-9a-f]+ [0-9]{4}:'`.

## Step 3 — Write the Spec

Create (or amend) `specs/NNNN-kebab-case-title.md` using this format:

```markdown
# NNNN — Title

**Status:** draft

## Purpose

<Why this capability is needed. What problem it solves. One to three sentences.
 For a follow-up to a frozen spec: which behavior it changes, set by which spec numbers.>

## Requirements

- REQ-1: The system SHALL <observable behavior>.
- REQ-2: The system SHALL <observable behavior>.
- REQ-3: The system SHALL NOT <undesirable behavior>.

## Scenarios

### Scenario: <descriptive name>
- **Given** <precondition>
- **When** <action>
- **Then** <observable outcome>

### Scenario: <descriptive name>
- **Given** <precondition>
- **When** <action>
- **Then** <observable outcome>

## Constraints

<Non-functional requirements: performance bounds, security needs, compatibility.
 Still expressed as observable behavior, not implementation choices.
 Omit this section if there are no constraints.>

## Open Questions

<Anything unresolved. Give each question its sound default if it has one
 (`Default: <value>`); only a question with none needs the user before implementation.
 Omit this section if there are no open questions.>
```

### Status

The Status line holds exactly one word and nothing after it:

- `draft` — being written or amended.
- `approved` — shown to the user at Step 4 with nothing left for them to decide, or the user said yes.
- `done` — its plan is closed out. Only the plan skill's Closeout sets this.
- `dropped` — the user abandoned the change.

No versions, dates or notes on that line. History lives in git; current behavior lives in `specs/CURRENT.md`.

### Rules

- Do **NOT** mention frameworks, libraries, file paths, or implementation patterns.
- Do **NOT** include effort classification — that belongs in the implementation plan.
- Do **NOT** include an "Approach" section — that belongs in the implementation plan.
- Requirements must describe **observable, testable behavior**.
- Use **SHALL** for required behavior, **SHALL NOT** for prohibited behavior.
- Scenarios use **Given-When-Then** to describe concrete behavioral examples.
- Requirements are the lines `- REQ-<n>: …` under `## Requirements`, numbered from 1. Never renumber or reuse an id; a removed requirement leaves a gap.
- Never edit a frozen spec, not even for a typo. The one exception is a project's one-off migration to this format, which may rewrite the Status lines and REQ ids of frozen specs.

## Step 4 — Show and go on

Show the user the spec file path and a brief summary of the requirements, set Status to `approved`, and go on in the same turn (to the plan, when `task` runs this). The user reads it while you work and stops you if needed.

Stop instead only for a hard stop: a secret, a destructive or hard-to-reverse step, an outward-facing step (push, merge, publish, send, deploy) that no standing rule authorizes for this repo, or a decision only the user can make, with no sound default. For a spec that is almost always an Open Question with no sound default: ask that one question, and leave Status at `draft` until it is answered. An Open Question with a sound default gets `Default: <value>` beside it and stops nothing.

If the user objects before the closeout commit, set Status back to `draft` and amend the spec; after that commit it is frozen, and the change gets a new spec. If they abandon the change, set it to `dropped`.
