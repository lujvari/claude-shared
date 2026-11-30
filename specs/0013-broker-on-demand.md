# 0013 — Stage broker on demand, from a pinned copy

**Status:** approved

## Purpose

Nothing starts `stage_broker.py watch`: it runs only while the owner keeps a WSL terminal open, so `--stage` boxes get no replies otherwise. The owner chose on-demand start (the launcher starts the broker when a `--stage` box launches) over a start at Windows logon. Starting it unattended raises one risk that already exists: the broker runs with Docker access (root-equivalent on the WSL side) from `tools/stage-broker`, which cd-stage mounts read-write and which is not under git. So everything the host runs must come from a pinned copy that the owner refreshes after review.

## Requirements

- REQ-1: `stage_broker.py install` SHALL copy the broker's code (`*.py` except `test_*.py`) from the folder it runs from to `<home>/bin`, replacing the previous copy as a whole, print each file as added, changed, removed or unchanged, record the source folder and bus in `<home>/bin/install.json`, and append an `install` audit record. Run from `<home>/bin` itself it SHALL exit 2.
- REQ-2: The broker run from `<home>/bin` SHALL default its bus to the one recorded in `install.json`; `CLAUDE_DOCKER_BUS_DIR` and an explicit argument still win.
- REQ-3: `watch` SHALL hold an exclusive lock on `<home>/watch.lock`; a second `watch` on the same home SHALL exit 0 saying one is already running, without serving.
- REQ-4: `watch --idle-exit S` SHALL exit 0 once no box is registered and no stack run file exists for S seconds in a row; without the flag `watch` runs until interrupted, as now.
- REQ-5 (claude-docker, cd-tools): the launchers SHALL default `CLAUDE_DOCKER_STAGE_BROKER` to `~/.stage-broker/bin/stage_broker.py`, and `stage_start` SHALL start `watch --idle-exit 600` detached (own session, output to `~/.stage-broker/watch.log`) before registering; a missing pinned copy fails the launch naming `install`.

## Scenarios

### Scenario: Review, then install
- **Given** a box changed `tools/stage-broker/service.py`
- **When** the host launches a `--stage` box
- **Then** the broker that starts is the installed copy, unchanged, until the owner runs `install` from the tree, which reports `service.py` as changed

### Scenario: First --stage launch
- **Given** no `watch` is running
- **When** the owner runs `cd-mep --stage myentrypoint`
- **Then** a detached `watch` starts and the box's `status` request gets a reply with no manual step

### Scenario: Second launch
- **Given** a `watch` is running
- **When** another `--stage` box launches
- **Then** the new `watch` exits at once and the running one serves both

### Scenario: Idle
- **Given** the last `--stage` box exited and its stack was torn down
- **When** 600 seconds pass with no registration
- **Then** `watch` exits, and WSL can idle down

## Decisions

- On demand over logon (owner's choice): the broker runs only while a `--stage` box can use it, and a logon start would keep the WSL VM up all day.
- The single-instance guard lives in the broker (a lock), not the launcher: the launcher always spawns, and duplicate spawns cost one short-lived process.
- A pinned copy rather than git: `tools/stage-broker` has no repository yet, and even with one the box could commit. The install step is the owner's review gate.
- `install` copies from whichever folder it runs from, so the owner runs it from the tree on WSL, where cd-stage edits land.

## Out of scope

- Putting `tools/stage-broker` under git.
- A start at logon or boot.
- Approvals (`approve` stays a manual owner step).
