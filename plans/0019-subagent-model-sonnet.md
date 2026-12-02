# Plan 0019 — Sonnet as the default subagent model in boxes

**Spec:** specs/0019-subagent-model-sonnet.md
**Effort:** simple
**Status:** done

## Changes

- `claude-docker/examples/settings.docker.json`: `"env": {"CLAUDE_CODE_SUBAGENT_MODEL": "sonnet"}`.
- `claude-docker/README.md`: one paragraph under the `settings.docker.json` section (what it does, what it doesn't move, the opt-out). Also fix the sentence there that says live changes apply "to that container's session only": `settings.json` sits on the shared volume, as `run.sh` records.
- `specs/CURRENT.md`: one line.
- `OPEN.md`: the live check.

## Steps

1. Pre-check in this box (2.1.325), headless `claude -p --model opus` in a scratch project, reading `message.model` from each subagent transcript:
   - (a) Shell env route: a general-purpose agent with no model, and one with `model: "opus"`.
   - (b) Settings `env` route, with `--settings` and the shell variable unset: a general-purpose agent with no model, and a scratch agent definition with `model: opus`.
2. Edit the template; `jq .` it. README, CURRENT.md, OPEN.md.
3. Commit, push. Post the exact `env` entry to the host, to apply to the live seed once the kits delegation rule is installed, followed by a `jq .` check.
4. Live (host applies the seed, then a fresh box): same check as step 1, without the shell variable.

## Acceptance Checklist

- [x] REQ-1: pre-check: an agent with no model reports `claude-sonnet-5-5`; template parses and has the entry. — verified: (a) and (b) both put the no-model general-purpose agent on `claude-sonnet-5-5`; the main session stayed on `claude-opus-5-5`.
- [x] REQ-2: pre-check: an agent with `model: "opus"` reports an Opus model. — verified: the call with `model: "opus"` (a) and the definition with `model: opus` (b) both ran on `claude-opus-5-5`.
- [x] REQ-3: README paragraph present (read). — verified: paragraph after the `settings.docker.json` section covers what it moves, Explore/Plan, and the opt-out.
- [x] Live: a fresh box with no shell variable, an agent with no model on `claude-sonnet-5-5` (after host seed update). — verified: relaunched `cd-tools` (2026-12-02), live seed carries the entry; a general-purpose Agent with no model wrote `message.model` = `claude-sonnet-5-5`, main session on `claude-opus-5-5`.
