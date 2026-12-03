<!-- inat:managed - DO NOT EDIT THIS SECTION -->

# --- kits/meta/context-hygiene.md ---
# Context Hygiene

The main conversation is re-sent on every call, so whatever lands in it is paid for until the next `/clear` or compaction. Tool output and file payloads fill most of it; the conversation itself is a small share. Keep bulk out of the main session:

- **Delegate exploration.** When an answer needs more than ~3 files, a sweep of a directory, or digging through logs, transcripts or large command output, hand it to a subagent (`Explore` for read-only search, `general-purpose` for multi-step work) and ask for the conclusion with `file:line` pointers, not dumps.
- **Size the subagent's model to the job.** Lookup-only delegations — `Explore`, or a `general-purpose` agent that only searches and reads — get `model: "sonnet"` (`"haiku"` for a pure locate-the-file sweep). Without it they inherit the main session's model, which is where most subagent spend goes. Review, critic and planning agents get `model: "opus"`; implementation agents follow the dev-workflow `delegation` rule.
- **Bound every command's output.** `head`/`tail`, `grep -c`/`-l`, `--quiet`, `--stat`; filter before printing. Never `cat` a whole log or print a full JSON response to find one field.
- **Read slices.** Locate with `grep -n`, then read that range. Don't re-read a file already in context unless it changed.
- **Analysis scripts print aggregates**, not rows.
- **Don't delegate the cheap stuff.** A known-file lookup, an edit, or a short command is cheaper inline; a subagent pays its own base prompt, so a two-file lookup costs more delegated.

Read these rules when relevant:
- .inat/rules/inat-usage.md — Read when the user asks to install/update/remove a kit, add/remove an agent, or anything that touches files under `.inat/`, `.claude/skills/`, or the inat-managed section of `CLAUDE.md`.
- .inat/rules/delegation.md — Read when implementing an approved plan (via /task, or "carry on with the spec/plan we just built") — which steps go to a sonnet subagent, and which model review and critic agents get.
- .inat/rules/spec-plan-code.md — Read before changing any file in a repo — every change goes spec, then plan, then code, and what is exempt.
- .inat/rules/write-down-open-items.md — Read when a blocker, deferred decision or unfinished work appears, and at session end — what earns an OPEN.md line, where the file goes, and how to keep it usable.

<!-- inat:end -->
