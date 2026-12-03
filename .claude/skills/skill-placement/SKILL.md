---
name: skill-placement
description: Decide where a new skill belongs — the shared kits repo or the consuming project's own `.claude/` — and wire it up correctly when it goes in kits. Use when a skill is about to be created or moved and its home is undecided, when it is unclear whether something should be a skill or a rule, or when a skill was added to the kits repo and the registry/kit.json/README still need updating. For writing, testing, or tuning the SKILL.md itself, use the skill-creator skill instead.
---

# Skill placement

Authoring a skill is covered by the `skill-creator` skill (Anthropic's official plugin — install with
`claude plugin install skill-creator@claude-plugins-official`). It knows how to write, eval and
description-tune a SKILL.md. What it does not know is this setup's convention for *where the file goes*.

## Skill or rule first

Before placing a skill, check it should be one:

- **Applies to nearly every answer** → a full rule (`priority: always`).
- **Occasional and Claude-only** → a pointer rule (`priority: contextual`, a "read X when Y" line).
- **The owner calls it by name, or it bundles files** → a skill.

A pointer rule and a skill both load on demand when the trigger matches. Hiding a skill from the
`/` menu with `user-invocable: false` is a patch, not the answer. An inat rule is one `.md` file
and can't ship a script or reference file, so anything with companion files stays a skill
(agent-bus, which ships `bus.py`, is one).

## Two homes, decided by reuse scope

**Reusable across projects → the kits repo** (`C:\dev\laslo\kits` on the host).

Draft under `kits/<kit>/skills/<name>/SKILL.md`, then update **three places** (per the repo's own
`CLAUDE.md`) — miss one and the skill exists but won't install:

1. `registry.json` — the top-level `kits` map.
2. `kits/<kit>/kit.json` — the `files[]` array.
3. `README.md` — the Kits table and the Structure tree.

Consumers install with `inat install kits/<kit>`; skills land in their `.claude/skills/<name>/`.

**Project-local only → the consuming project's `.claude/skills/<name>/SKILL.md`.** No kit machinery,
no registry, lives and dies with the project. Right when the skill depends on one project's domain.

## Which one

Most general workflow skills belong in kits — that is the standing preference, and a skill left
project-local has to be re-derived the next time the same need appears elsewhere. Put it in the
project only when it would be meaningless outside that project. If it is genuinely unclear, ask.
