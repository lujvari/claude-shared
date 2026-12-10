# 0026 — Sweep leftover launch stage dirs

**Status:** done

## Purpose

Each `run.sh` launch copies the host `agents`, `commands`, `skills` and the wrapper `hooks` into `~/.cache/claude-docker/host.XXXXXX` and bind-mounts them into the box. The EXIT trap removes the dir, but a killed launch never runs it: 175 were left on WSL by 2026-10-28, each a full skills copy. Nothing sweeps them.

## Requirements

- REQ-1: A launch SHALL record its own PID in its stage dir (`.owner`) right after creating it.
- REQ-2: Before creating its stage dir, a launch SHALL remove every `host.*` dir whose `.owner` PID is no longer running.
- REQ-3: A `host.*` dir with no `.owner` (made before 0026, or by a launch between `mktemp` and writing `.owner`) SHALL be removed only when it is older than one day and no container labelled `claude-docker.box` is running (in practice: the first launch after a reboot or Docker restart); when `docker` can't be asked, it SHALL be kept. Mount sources are not used: Docker Desktop on WSL may report bind sources under a translated path.
- REQ-4: The sweep SHALL never fail or slow a launch beyond one `docker ps`, and only when an old dir without `.owner` exists.

## Scenarios

### Scenario: Killed launch (REQ-1, REQ-2)
- **Given** `host.a` whose `.owner` PID is dead and `host.b` whose `.owner` PID is running
- **When** a launch starts
- **Then** `host.a` is gone and `host.b` is untouched

### Scenario: Pre-0026 leftovers (REQ-3)
- **Given** `host.c` without `.owner`, two days old, and `host.e` without `.owner`, one minute old
- **When** a launch starts with no claude-docker box running
- **Then** `host.c` is gone and `host.e` stays
- **When** instead a claude-docker box is running, or `docker` is missing
- **Then** both stay

## Out of scope

- Other caches under `~/.cache/claude-docker` (locks, auth staging, features state).
