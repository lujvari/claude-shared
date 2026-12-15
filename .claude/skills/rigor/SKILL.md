---
name: rigor
description: When planning a change, walk through nine mandatory gates that must each pass before code lands. Designed to catch repo-convention slips, under-evidenced guesses, and assumption-patching before they cost a review cycle.
---

# Rigor — Planning Discipline Gates

Run this between writing a plan and writing code. Every gate must explicitly pass — state pass/fail per gate before moving on. Never skip a gate; if a gate is genuinely not applicable, say why in one line and continue.

This file is the operational checklist. If the project keeps the doctrine behind the gates (e.g. `standards/planning-discipline.md`), read it there.

## Gate 1 — Verify-before-claim

**Forces:** Every architectural statement in the spec/plan ("this dir is for X", "the convention is Y", "Z file already exists") must be backed by a tool call (`Glob`, `Grep`, `Read`). So must every claim about the shape of an outside service's reply (an MCP tool, an HTTP API, an SDK object) that the plan or its test fakes depend on.

**How to apply:** Re-read the plan you just wrote. For each claim about repo state, confirm with a tool. State each claim as "verified by <tool>" or fix it.

For a reply shape, capture the reply through the same client library and call path the code uses, and build the test fakes from that capture. Seeing it through a different client (the agent's own MCP tool, curl, a web console) does not verify it: clients unwrap replies differently. One shows an MCP tool's structured content, say, while the code reads the text content blocks, where a list may arrive as one block per item. A fake copied from the wrong view passes its unit tests while the live feature silently does nothing. If the code's path can't reach the service from where you plan, mark the shape unverified in the plan and give it a live acceptance item.

A live acceptance item names an environment that can actually reach the dependency: its network, and credentials for it. A local or staging stack without them can't run it.

**Pass criterion:** Zero unverified claims about repo state. Every reply shape the plan relies on is either captured through the code's own path, with fakes built from it, or marked unverified and checked by a live acceptance item. Every live acceptance item names an environment that can reach its dependency.

## Gate 2 — Spec rigor

**Forces:** REQs are observable, user-facing behaviors — not implementation details. Every REQ has at least one Given/When/Then scenario.

**How to apply:** For each REQ, ask "could a black-box test detect this?" If no, rewrite. If a REQ mentions httpx/files/env-vars/SDK shape, move it to the plan.

**Pass criterion:** Every REQ is observable; every REQ has ≥1 scenario.

## Gate 3 — Plan completeness

**Forces:** Every spec REQ maps to ≥1 acceptance test in the plan. Every new file cites a precedent in the repo OR explicitly says "no precedent — new pattern, here's why". Migrations that touch a core contract enumerate their real call-site blast radius rather than estimating it.

**How to apply:** Make the REQ→test map explicit (table or bulleted). For each new file, state the precedent path or write "new pattern: <reason>". When the change alters a core contract's **return type or shape** (e.g. a classifier/worker/store signature), the plan's Changes section MUST list the affected call sites from an actual `grep` of the symbol — not an estimate. (An estimated blast radius has missed real call sites before; the grep takes seconds.)

For a numbered spec/plan pair, run the `plan` skill's checker from the project root: `python3 "<rigor dir>/../plan/spec-check.py" NNNN` (`python` on Windows), where `<rigor dir>` is the base directory shown when this skill loaded. Any `[pairing]` finding fails this gate; `[status]`, `[done]` and `[tests]` findings don't apply before closeout (`[tests]` flags tests the plan has yet to write). If the script isn't there (the `plan` skill not installed beside this one) or it exits 2, say so and map REQs to items by hand.

**Pass criterion:** Every REQ has a test; every new file has a precedent or a justified "new pattern" note; any core-contract return-type/shape change carries a grep-derived call-site list.

## Gate 4 — Rewrite-not-patch detector

**Forces:** When a foundational planning assumption breaks (token TTL, auth shape, file location, data shape), stop. Declare a rewrite. Start the plan fresh. Do not amend.

**How to apply:** Re-read the planning conversation. List every "we initially thought X, then found Y" moment. If any are foundational (touch the architecture, not just a constant), rewrite the plan from scratch, in place under the same number, and say "rewrite" in the commit message. Never put a version in its Status line. Once a plan is `done` it is frozen: a pivot after that is a new number (see the `spec` and `plan` skills).

**Pass criterion:** No silent amendments to broken assumptions. Every architectural pivot resulted in a clean plan, not a patch.

## Gate 5 — Self-audit pass

**Forces:** A second pair of eyes (Plan subagent in critic mode) reads the plan and reports holes before code lands.

**How to apply:** Launch one `Plan` subagent with `model: "opus"`, `effort: xhigh` and the prompt "find what's wrong, missing, under-evidenced, or rationalized in this plan — do NOT redesign, only critique. Cite file paths and line numbers from the plan." Receive the critique, address each finding (fix or push back with reasoning).

**Pass criterion:** Every finding from the audit is either fixed in the plan or has a one-line rationale for why it's accepted as-is.

## Gate 6 — External review (opt-in)

**Forces:** Heavyweight multi-agent review before merge — for substantial changes the user wants extra confidence on.

**How to apply:** User invokes `/ultrareview` (Claude cannot launch it). Mention this gate exists when the work is genuinely large; do not run it as a default.

**Pass criterion:** N/A — opt-in. Skip with a one-line "not invoked" note when not run.

## Gate 7 — Implementation-readiness assertion

**Forces:** Before writing code, explicitly state pass/fail per prior gate. Any fail blocks code.

**How to apply:** Print a short pass/fail table covering gates 1–5 (and 6 if invoked). A fail whose fix needs no decision from the user (a missing acceptance item, an unverified claim, a wording slip): fix it, re-run the gate, and go on. If the fix changes a requirement or the plan's approach after the user has seen them, say so in one line. Stop for the user only on a fail whose fix needs their decision, or on a hard stop: a secret, a destructive or hard-to-reverse step, an outward-facing step (push, merge, publish, send, deploy) that no standing rule authorizes for this repo, or a decision only the user can make, with no sound default. No code until the table is all-pass.

**Pass criterion:** All-pass table, surfaced to the user.

## Gate 8 — Post-implementation simplify

**Forces:** Run the existing `simplify` skill on changed code before commit.

**How to apply:** Invoke `Skill` with `skill: simplify`. Address findings.

**Pass criterion:** `simplify` run, findings addressed or explicitly accepted.

## Gate 9 — Self-reflect

**Forces:** Identify recurring frictions worth codifying. Catch the next class of mistake before it costs a session.

**How to apply:** Invoke `Skill` with `skill: reflect-session` (from the `meta` kit; if it isn't installed, ask the question in Step 9 of `task` instead and print the answer). The skill asks the canonical question, prints its yes/no proposal to chat, and writes the result to `.claude/reflections/<YYYY-MM-DD>-<slug>.md`. Do not implement any proposed change unilaterally — surface it to the user.

**Pass criterion:** `reflect-session` ran; output captured in `.claude/reflections/`.

---

## How this integrates with `/task`

`/task` calls `/rigor` automatically between plan-creation (Step 4) and implementation (Step 5), and again at the end (Step 9). You may also invoke `/rigor` standalone against an existing spec/plan pair when you want a sanity check.
