# 0025 — run.sh never exits silently

**Status:** done

## Purpose

`claude-docker/run.sh` runs under `set -euo pipefail` with no `ERR` trap. Any command that fails without printing (a `grep -q`, a `cd`, a `$(…)` in an assignment) ends the launch with rc=1 and nothing on screen. The control session hit this from a non-interactive WSL shell and could not tell which check failed. Fixing the class, not the one instance, closes it without a WSL repro.

## Requirements

- REQ-1: When a command in `run.sh` (including inside its functions and command substitutions) fails and `set -e` ends the script, `run.sh` SHALL print one line to stderr naming the script line, the failing command and its exit code.
- REQ-2: Commands whose failure is already handled (`if`, `||`, `&&`, `!`) SHALL print nothing extra, and explicit `exit N` paths SHALL keep their own messages only.

## Scenarios

### Scenario: Unhandled failure (REQ-1)
- **Given** a command in `run.sh` fails with rc=1 outside any handled context
- **When** `set -e` ends the script
- **Then** stderr shows `claude-docker: run.sh line <N>: '<command>' failed (rc=1)` and the exit code stays 1

### Scenario: Handled failure (REQ-2)
- **Given** `run.sh --help`, which runs checks such as `[ -f … ] && …` that fail as a matter of course
- **When** it runs
- **Then** it prints the usage only and exits 0

## Out of scope

- Finding the specific check the control session hit; it will name itself on the next occurrence.
- `launchers/*` and `entrypoint.sh`.
