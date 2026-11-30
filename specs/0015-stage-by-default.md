# 0015 — Stage for every box that has a stack

**Status:** approved

## Purpose

`--stage PROJECT` is opt-in per launch, so a box whose project has a stack only gets it when the owner remembers the flag. The owner decided every box gets stage, but only boxes whose project has Docker work to run; most boxes have none. The broker already holds the one fact that separates the two: an owner-written `stacks/<project>/stage.json` whose `project_dir` is that project's folder. So the launcher asks the broker which stack, if any, serves the box's first workspace, and stages the box only then.

## Requirements

- REQ-1: `stage_broker.py lookup DIR` SHALL print the name of the one project whose `stage.json` `project_dir` resolves to the same real path as DIR and exit 0; with no match it SHALL print nothing and exit 1; with more than one match it SHALL print the names to stderr and exit 2.
- REQ-2 (claude-docker, cd-tools): `run.sh` without `--stage` SHALL run `lookup` on the first workspace's host path and, on a match, stage the box for that project as `--stage` would; `--no-stage` SHALL skip the lookup. An explicit `--stage PROJECT` keeps today's behaviour.
- REQ-3 (claude-docker, cd-tools): when staging was chosen by lookup rather than `--stage`, any staging failure (no pinned broker, registration refused, the key's stage lock held by another live box) SHALL print one warning and launch the box without stage instead of aborting.

## Scenarios

### Scenario: Box with a stack
- **Given** `stacks/myentrypoint/stage.json` has `project_dir` `/mnt/c/dev/myEntryPoint`
- **When** the owner runs `cd-mep` with no `--stage`
- **Then** the box is staged for `myentrypoint`, as with `--stage myentrypoint`

### Scenario: Box without one
- **Given** no `stage.json` names the box's first workspace
- **When** the box launches
- **Then** it launches exactly as today, with no stage and no message

### Scenario: Second box of a staged project
- **Given** a staged `cd-mep` box is running
- **When** a second `cd-mep` box launches without `--stage`
- **Then** it warns that stage is held by the running box and launches without stage

## Decisions

- The match is the stack's `project_dir` against the first workspace, exact after resolving links: the owner already writes `project_dir` per stack, so no second list of projects to keep in step. `cd-ct --cwd SBP.DataChecks` still matches, since `--cwd` does not change the first workspace.
- Lookup reads only host-side `~/.stage-broker`, so a box cannot make itself staged; it can only use a stack the owner defined and approved.
- Auto-staging degrades to no stage rather than failing, so a missing broker never blocks ordinary work; an explicit `--stage` still fails loudly, as the owner asked for it.
- This settles the deferred "--stage in launchers by default" item: the default lives in `run.sh` for every box, not in per-project launchers.

## Out of scope

- Matching a workspace below or above `project_dir`.
- Choosing among several stacks for one folder (REQ-1 refuses it instead).
