---
name: delegation
description: Read when implementing an approved plan (via /task, or "carry on with the spec/plan we just built") — which steps go to a sonnet subagent, and which model review and critic agents get.
---

# Delegation

While you carry out an approved plan, the main session orchestrates, critiques and validates. It does not make the bulk edits itself. The main session runs on the expensive model and is re-sent on every call; a subagent on a cheaper model doing the edits costs a fraction of that.

- **Multi-file steps go to a subagent.** A plan step that reads or changes several files goes to an Agent, `subagent_type: general-purpose`, `model: "sonnet"`. The brief is the step: the files, the change, and how to prove it. Ask for a short report: a diff summary plus the proof output, no file dumps.
- **Small edits stay inline.** A one-file or trivial edit is cheaper done yourself; a subagent pays its own base context.
- **One step at a time.** Run steps one after another, unless they touch separate files.
- **Prove it yourself.** After each delegated step, the main session runs the proof itself (tests, the app, the grep) and reads the diff. It does not trust the report alone. A failed proof goes back to the subagent with the output in hand.
- **Judgment stays on opus.** Review, critic and planning subagents get `model: "opus"` explicitly, since the subagent default may be sonnet.
