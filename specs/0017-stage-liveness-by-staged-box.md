# 0017 — A registration lives only while its staged box runs

**Status:** approved

## Purpose

The broker keeps a registration (and its stack and the on-demand `watch`) alive while any container carries that box's `claude-docker.bus-key` label. Every box of a project shares that key, staged or not. On 2026-11-27 a `cd-tools --stage myentrypoint` box left `registry/tools.claude-shared.json` and its run file behind; four days later an unstaged `cd-tools` box with the same key still kept them "live", so the reaper never cleared them and `watch --idle-exit` never exited. Since 0015, an unstaged box of a staged project (the second `cd-mep`) is a normal sight, so this will recur.

## Requirements

- REQ-1 (claude-docker, cd-tools): `run.sh` SHALL label every box `claude-docker.stage-key=<key>` when the box is staged, and with an empty value otherwise.
- REQ-2: the broker SHALL count a registration as live only while a running container has a non-empty `claude-docker.stage-key` equal to the registration's key; `claude-docker.bus-key` SHALL no longer count.

## Scenarios

### Scenario: Unstaged box with the same key
- **Given** a registration for key `tools.claude-shared` whose staged box has exited without teardown
- **And** an unstaged `cd-tools` box with bus key `tools.claude-shared` is running
- **When** the reaper runs after the grace period
- **Then** it tears the stack down and removes the registration

### Scenario: Staged box still running
- **Given** a staged `cd-mep` box labelled `claude-docker.stage-key=myEntryPoint`
- **When** the reaper runs
- **Then** the registration and stack stay

## Decisions

- A label set at `docker run` rather than a container id in the registry: registration happens before the container exists, and the reaper already lists containers by label.
- Rollout order: REQ-1 first, then the owner installs REQ-2 while no staged box runs. A staged box launched before REQ-1 has no `stage-key` label and would be reaped by the new broker after the grace period.

## Out of scope

- Detecting a stale registration at launch time (the launcher's "a running container already has the key" check stays on `bus-key`).
