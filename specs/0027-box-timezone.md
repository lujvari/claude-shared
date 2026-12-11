# 0027 — Boxes run on the owner's local time

**Status:** done

## Purpose

Every box runs on UTC: `TZ` is unset and `/etc/localtime` points to `Etc/UTC`. The Claude Code UI ("done 1:14 PM"), `date`, and every hook and shell timestamp show UTC, not the owner's time (Amsterdam, CET/CEST). Reported from the cis box (bus 20261210T132301Z-7ad865); it applies to every box, since all launch through `run.sh`.

## Requirements

- REQ-1: A box SHALL run in the launch host's time zone: `date` inside it SHALL print the same zone and wall-clock time as the host shell that launched it.
- REQ-2: The owner SHALL be able to pin the zone for every box with `CLAUDE_DOCKER_TZ` (an IANA name such as `Europe/Amsterdam`), overriding the host zone.
- REQ-3: When the host zone can't be determined, or `CLAUDE_DOCKER_TZ` is not a usable zone name, the box SHALL still launch, on UTC; a bad `CLAUDE_DOCKER_TZ` SHALL say so on stderr.

## Scenarios

### Scenario: Host zone followed (REQ-1)
- **Given** the host's `/etc/localtime` links to `…/zoneinfo/Europe/Amsterdam` and `CLAUDE_DOCKER_TZ` is unset
- **When** a box launches
- **Then** `date` in the box prints CET or CEST, and the hour matches the Windows clock

### Scenario: Override (REQ-2)
- **Given** `CLAUDE_DOCKER_TZ=America/New_York`
- **When** a box launches
- **Then** the box runs on `America/New_York`, whatever the host zone

### Scenario: Unknown or bad zone (REQ-3)
- **Given** the host `/etc/localtime` is missing or not under a `zoneinfo/` tree, and there is no `/etc/timezone`
- **When** a box launches
- **Then** it launches on UTC
- **Given** `CLAUDE_DOCKER_TZ='../../etc/passwd'`
- **When** a box launches
- **Then** it launches on UTC and stderr names the rejected value

## Out of scope

- Containers of a project's stage stack (stage broker); they keep their own compose settings.
- Changing the image's `/etc/localtime`; `TZ` alone is enough (the image ships `/usr/share/zoneinfo`).
