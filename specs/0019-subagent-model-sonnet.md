# 0019 — Sonnet as the default subagent model in boxes

**Status:** approved

## Purpose

Subagents are 23% of 30-day box spend, and most of them inherit Opus 5.5 from the main session. A subagent that needs Opus (review, critic, planning) asks for it by name: the kits box is adding a delegation rule for that in parallel. The rest should default to Sonnet. Asked by the host control session on 2026-12-01, owner-approved (bus 20261201T125838Z-15d297).

## Requirements

- REQ-1: The settings seed `claude-docker/examples/settings.docker.json` SHALL set `env.CLAUDE_CODE_SUBAGENT_MODEL` to `sonnet`, so a subagent started with no model in a box runs on Sonnet.
- REQ-2: A subagent given a model, either in its call or in its agent definition's `model:` field, SHALL keep that model. `CLAUDE_CODE_SUBAGENT_MODEL_FORCE` is not set.
- REQ-3: The README section on `settings.docker.json` SHALL say what the entry does and how to opt out.

## Scenarios

### Scenario: Agent with no model
- **Given** a fresh box whose seed has the entry
- **When** the main session (Opus) starts a general-purpose Agent with no model
- **Then** that agent's transcript shows `message.model` = `claude-sonnet-5-5`

### Scenario: Agent that names a model
- **Given** the same box
- **When** an Agent is started with `model: "opus"`
- **Then** its transcript shows an Opus model

## Decisions

- Use the `sonnet` alias, not a pinned `claude-sonnet-5-5`. It is Sonnet 5.5 today and follows the next Sonnet release without an edit. The docs accept both forms.
- Put it in the settings `env` block rather than a `run.sh -e`. It is a personal cost choice, and the seed is the owner's config layer. A settings `env` value also beats the shell env.
- Also covered: agent-team teammates, Workflow agents with no model, and the agents built-in skills start without naming a model (for example `/code-review` and `/simplify`); all of these fall to Sonnet. That is the cost intent. A review that needs Opus must name it.
- Opt-out: remove the entry from the host seed, which applies to every box from its next start. Setting the variable in the shell or with `run.sh -e` does nothing, because the settings value wins. For a single agent, pass `model`.
- Order: the host applies the seed only after the kits delegation rule is installed, then checks it with `jq .`. The seed is shared by every box, so invalid JSON would cost every box its hooks and deny rules.
- Not forced. Per the docs (sub-agents, "Choose a model"), the precedence is call `model` > definition `model:` > `CLAUDE_CODE_SUBAGENT_MODEL` > the parent's model. So explicit Opus requests survive.
- The live seed is the host's `~/.claude/settings.docker.json`, which is read-only in a box. The host applies the same entry there. This repo holds only the template.

## Out of scope

- Built-in Explore and Plan: their definitions say `model: inherit`, which takes precedence, so they stay on the parent's model (Opus). By count, that is about a fifth of box subagent launches (41 + 41 of 392 transcripts). Moving them needs an explicit `model` in the call, which is the kits rule's job.
- Measuring the spend change: the host re-runs its 30-day breakdown later.
- Forks: they run on the parent's model by design.
- Host sessions.
