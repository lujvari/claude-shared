# 0010 — Start a box's Claude in a subfolder

**Status:** approved

## Purpose

A box always starts Claude at the root of its first workspace. Some workspaces are groups, not repos: `sbp/ct` holds several SBP.* repos and is not a git repo itself. Project-scoped Claude config is looked up from the start directory (`CLAUDE_PROJECT_DIR`). That includes the execute-run guard in `.claude/settings.local.json`. So in such a box, a repo's own project config never applies. The sbp.ct box cannot run an unattended execute-run on SBP.DataChecks for that reason. A launch option sets the start directory without changing what is mounted or the box's name.

## Requirements

- REQ-1: `run.sh` SHALL accept `--cwd DIR` and `--cwd=DIR`, where DIR is relative to the first workspace, and start Claude in that directory inside the box.
- REQ-2: `--cwd` SHALL NOT change the mounts, the box key, or the agent-bus mailbox.
- REQ-3: `run.sh` SHALL refuse, before it mounts or launches anything, a `--cwd` with no value, an absolute DIR, a DIR with a `..` component, or a DIR that is not an existing directory inside the first workspace once symlinks are resolved.
- REQ-4: The `cd-*` launchers SHALL pass `--cwd` through unchanged.

## Scenarios

### Scenario: Start in a repo inside a group workspace
- **Given** `cd-ct --cwd SBP.DataChecks`
- **When** the box starts
- **Then** Claude's working directory is `/workspaces/ct/SBP.DataChecks`, and the mailbox key is still `sbp.ct`

### Scenario: Escaping the workspace
- **Given** `--cwd ../other`, `--cwd /etc`, or `--cwd` pointing at a symlink that leads outside the first workspace
- **When** `run.sh` parses its arguments
- **Then** it exits 1 with a message naming `--cwd`, and starts no container

### Scenario: Missing directory
- **Given** `--cwd NoSuchDir`
- **When** `run.sh` parses its arguments
- **Then** it exits 1 with a message naming the directory

## Out of scope

- A per-launcher default subfolder.
- Starting in a second or later workspace.
