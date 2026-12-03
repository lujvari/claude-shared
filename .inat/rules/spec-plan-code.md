---
name: spec-plan-code
description: Read before changing any file in a repo — every change goes spec, then plan, then code, and what is exempt.
---

# Changes: spec → plan → code

Any change to a repo goes spec → plan → code, in that order. Write the spec and plan and show them to the user, then start the code in the same turn; stop first only for an open choice with no sound default. An outward or destructive step stops when you reach it. The user reads along and stops you if needed.

- **Rigor where it exists.** If the repo has a `rigor` skill (`.claude/skills/rigor/`), run its gates between plan and code and show the pass/fail table. Where it doesn't, spec → plan → code is the floor; apply the rigor gates informally if the checklist is reachable (a user-level `rigor` skill, say).
- **Spec:** what changes and why, acceptance criteria, what is out of scope. **Plan:** files touched, steps in order, how each step is proven (by running it, not only by unit tests). Short is fine; three lines for a small change is still a spec.
- **Where they live:** the project's own convention (`specs/` + `plans/`, `docs/specs/`, `/task`, …). No convention: solo repos commit `specs/NNNN-*.md` + `plans/NNNN-*.md`; repos other people touch keep them out of the tree (MR description, or in chat before code) unless the team already does this.
- **Order with other gates:** a gate the user's own rules put before specs (an automation payback check, say) runs first. A project's own process decides the shape, never whether the steps happen.
- **Exempt:** questions and read-only investigation; typo, comment, formatting and one-line config changes; reverts; ops commands that change no repo file; work that already has an approved plan (`/plan`, a prepare-run task file); prose and documentation — knowledge-base content (session notes, decisions, findings), docs pages, READMEs, writing projects — and tracker files (`OPEN.md`, `BACKLOG.md`).
- **Unsure whether it's trivial? It isn't.** Write the short spec.
