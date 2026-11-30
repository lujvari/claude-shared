# 0011 — Stage broker state outside the code tree

**Status:** approved

## Purpose

The stage broker (spec 0002) keeps its state next to its code: `stacks/<project>/stage.json` and `stage.env`, approvals, pending definitions, snapshots, run files, `audit/log.jsonl` and `broker.json` all default to `tools/stage-broker`. cd-stage (spec 0008) mounts that tree read-write, so the box doing broker work can rewrite approvals, stage env values and the audit log, which spec 0002 meant to be host-side config the box never sees. Moving the default home out of the dev root closes that before more stacks (CT first) are added.

## Requirements

- REQ-1: The broker's home SHALL default to `~/.stage-broker` of the user running it; an explicit `home` argument and then `STAGE_BROKER_HOME` still take precedence.
- REQ-2: The broker SHALL refuse to run, exit 2 and print no other output than the reason, when the resolved home is its own code directory or lies inside it.
- REQ-3: After the owner moves the state, the code tree SHALL hold code and tests only: no `stacks/`, `pending/`, `snapshots/`, `runs/`, `audit/` or `broker.json`.
- REQ-4: The CLI docstring and `specs/CURRENT.md` SHALL name the new default.

## Scenarios

### Scenario: Default home
- **Given** neither `home` nor `STAGE_BROKER_HOME` is set
- **When** any broker command runs
- **Then** it reads and writes under `~/.stage-broker`

### Scenario: Home inside the code tree
- **Given** `STAGE_BROKER_HOME` points at the broker's code directory or a folder below it
- **When** any broker command runs
- **Then** it exits 2 naming the home and saying state must live outside the code tree, and touches nothing

### Scenario: Moved state still serves
- **Given** the owner has moved the state to `~/.stage-broker` on WSL and restarted `watch`
- **When** `cd-mep --stage myentrypoint` asks for `up`
- **Then** it gets an `up` reply against the existing approval, and the audit chain still verifies

## Decisions

- `~/.stage-broker` rather than a folder under the dev root: every box mounts some part of the dev root, and `~` on WSL is mounted into none of them.
- No automatic migration. The broker does not move files: the move happens once, by the owner, on WSL. Stored state holds no absolute home paths (run files are compose configs, approvals hold hash and config), so a plain `mv` keeps it valid.
- Refusing a home in the code tree, not just changing the default, so a leftover `STAGE_BROKER_HOME` cannot quietly bring the box-editable layout back.

## Out of scope

- Autostart of `watch` (separate OPEN item).
- The CT stack definition (waits on this change).
- claude-docker docs: they name where the broker's code lives (`tools/stage-broker`), which does not change.
