# 0011 — cd-tools without kits

**Status:** approved

## Purpose

Spec 0005 kept `laslo/kits` mounted in cd-tools for work that spans both repos. In practice the mount made cd-tools look like a kit box: on 2026-11-28 the host sent a pure kit skill bug there, not to cd-kits. It also meant two boxes edited one kits checkout at the same time. cd-tools now mounts only `tools/claude-shared`. Work that spans both repos adds kits for that one launch with `cd-tools +laslo/kits`.

## Requirements

- REQ-1: `cd-tools` SHALL launch with `tools/claude-shared` as its only workspace, keeping `--claude-auth --tools --gh`.
- REQ-2: `cd-tools +laslo/kits` SHALL still mount kits beside claude-shared, with claude-shared as the primary workspace.
- REQ-3: The cd-tools and cd-kits headers, `launchers/README.md` and `specs/CURRENT.md` SHALL say that kit work routes to cd-kits, and that cd-tools adds kits only for a one-off with `+laslo/kits`.

## Scenarios

### Scenario: Default launch
- **Given** the owner runs `cd-tools`
- **When** the box starts
- **Then** only `/workspaces/claude-shared` is mounted, and the mailbox key is `tools.claude-shared`

### Scenario: Cross-repo one-off
- **Given** the owner runs `cd-tools +laslo/kits`
- **When** the box starts
- **Then** both trees are mounted, and the working directory is `/workspaces/claude-shared`

## Out of scope

- cd-kits itself, which still mounts kits only.
- Where the `cd-up` fleet places cd-tools.
