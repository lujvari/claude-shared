# 0018 — family-board MCP only in the cd-dev box

**Status:** approved

## Purpose

Every box started with `--brain` (every `cd-*` launcher) seeds both `brain` and `family-board` as user-scope MCP entries in `~/.claude.json`. That file sits on the shared `claude-code-root` volume, so every box sees family-board, and `claude mcp remove` never sticks because the next `--brain` start adds it back. The owner wants family-board only in the cd-dev box (the dev-root session that handles cross-project and family work). Brain stays in every box. Asked by the host control session on 2026-12-01, owner-approved; the owner accepts that the cd-board box loses it too.

## Requirements

- REQ-1: When both Brain variables are set and `/workspaces/dev` is a directory, the entrypoint SHALL make sure a local-scope HTTP MCP entry `family-board` exists for the project `/workspaces/dev`, with the same URL and placeholder headers as before.
- REQ-2: When both Brain variables are set, the entrypoint SHALL remove a user-scope `family-board` entry if one exists, through `claude mcp remove`, never by rewriting `~/.claude.json`.
- REQ-3: The `brain` entry SHALL stay user scope and add-if-missing, unchanged.
- REQ-4: A failed add or remove SHALL only warn; the box still starts.

## Scenarios

### Scenario: A project box after the change
- **Given** `~/.claude.json` has a user-scope `family-board` entry from before
- **When** a `cd-tools` box starts with `--brain`
- **Then** the user-scope `family-board` entry is gone, `brain` is still there, and `claude mcp list` in the box shows no `family-board`

### Scenario: The cd-dev box
- **Given** a `cd-dev` box starts with `--brain` and its working directory is `/workspaces/dev`
- **When** `claude mcp get family-board` runs there
- **Then** it reports local scope and Connected, and `claude mcp get brain` still reports user scope

### Scenario: Restart is idempotent
- **Given** the entries are already in their target state
- **When** any box starts again
- **Then** the entrypoint adds and removes nothing and prints no warning

## Decisions

- Local scope keyed to `/workspaces/dev` instead of a per-box config file. Local scope lives in the same shared `~/.claude.json`, but under `projects["/workspaces/dev"]`, so only a session whose project is the dev root sees it. Checked in 2.1.325: a local-scope entry is not visible from a subdirectory or a sibling. The dev root is not a git repo, so the key is the directory itself.
- Seeding depends on the mount (`/workspaces/dev` exists), not on the launcher name, because `CLAUDE_DOCKER_BOX` reaches the container only as a label, not as an environment variable. Any box whose first workspace is the dev root (`cd-dev`, or `cd-tools +.`) seeds it, which is the intent. A dev root renamed away from `dev` loses it: the path is hard-coded like the rest of the docs.
- This hides the tools. It does not withhold access: every `cd-*` box still holds the Access token family-board admits. The owner chose cd-dev knowing it is the box most exposed to prompt injection (`launchers/cd-dev`).
- The retire step runs on every `--brain` start, guarded by a presence check (a second `claude mcp remove` exits 1). Two boxes starting together may both try it; the loser only warns.
- Images built before 0018 still add the user-scope entry back: the `monolith` rollback image and the 0014 `slim` worktree images. Each start of the current image removes it again. So the retire step stays until no pre-0018 image is launched, and the 0014 branch rebases onto 0018 before it lands.
- No separate declarative MCP list for now. The owner suggested a merge-style list like `settings.docker.json`. With two entries and one retired, the add-if-missing and remove-if-present calls in `entrypoint.sh` already serve as that list. Revisit at the third entry.

## Out of scope

- A cd-dev session started with `--cwd <subdir>`: it does not see family-board (local scope is per directory).
- The host's own family-board setup.
- Removing a local-scope `family-board` someone added by hand in another project.
