# 0028 — cd-e42 launcher

**Status:** done

## Purpose

Entry #42 (`laslo/entry-42`) is the primary lane from the 2026-12-14 triage and
needs its own box. Requested by the control session (bus 20261214T092343Z-3547c3).

## Requirements

- REQ-1: `cd-e42` SHALL launch a box with `laslo/entry-42` as its only and primary workspace (mailbox key `laslo.entry-42`), forwarding `--claude-auth --gh` and no `--with` feature.

## Scenarios

### Scenario: Launch
- **Given** the owner runs `cd-e42`
- **When** the box starts
- **Then** its working directory is `/workspaces/entry-42`, it can push to the private `github.com/lujvari/entry-42`, and no other tree is mounted

## Decisions

- Modelled on `cd-board`, minus its `--with playwright` and the `laslo/architecture` mount: Stage 0 runs Unity on the Windows host, the box only edits the design KB and C# scripts, and entry-42 is not in the LikeC4 model.
- Not in the `cd-up` fleet, like `cd-board`; nothing asked for it.

## Out of scope

- Linking `~/bin/cd-e42` and creating the mailbox (host, control session).
