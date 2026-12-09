# Plan 0023 — `--claude-auth` survives a host re-login

**Spec:** specs/0023-claude-auth-sync.md
**Effort:** moderate
**Status:** done

## Approach

A small Python helper, `claude-docker/lib/claude_auth_sync.py`, does the file work, because it needs portable mtime, hashing, JSON checks and locking (`fcntl.flock` on a lock file in the staging dir), and `run.sh` already depends on python3. Two subcommands:

- `seed HOST STAGING`: creates the staging dir (0700), copies the host file when staging is missing, else one pass. Exit 1 only when the host file is missing.
- `loop HOST STAGING [--interval 5]`: a pass every interval until `run.sh` exits or dies; errors go to `sync.log` in the staging dir, once per distinct message. A failed `seed` makes `run.sh` warn and fall back to the direct host-file mount, so a launch is never blocked by the sync.

A pass keeps a `last` file (sha256 of the content last synced, never the content) next to the staging file, and decides as REQ-3 says. Copies open the destination with `O_WRONLY|O_TRUNC` (no `O_CREAT` for the host file) and write the bytes in one call, then fsync.

`run.sh`: in the `--claude-auth` block, run `seed`, mount the staging file instead of the host file, and start `loop` in the background with its PID kept; the existing EXIT trap gains a `kill` of that PID. Update the help text, the comment and the README row.

## Changes

- `claude-docker/lib/claude_auth_sync.py` — new.
- `claude-docker/lib/test_claude_auth_sync.py` — new: seed on a missing staging; host-only, staging-only and both-changed passes; invalid JSON skipped; missing host left alone and not recreated; inode of the destination unchanged by a copy; lock serializes two passes; nothing printed contains the file content.
- `claude-docker/run.sh` — the `--claude-auth` block, the EXIT trap, the help text.
- `claude-docker/README.md` — the `--claude-auth` row.
- `specs/CURRENT.md` (closeout) — the `--claude-auth` line.

## Steps

1. Helper and its tests. Proof: `python3 -m unittest claude-docker/lib/test_claude_auth_sync.py` passes.
2. `run.sh` wiring. Proof: `bash -n run.sh`; a stub-docker run with `--claude-auth` and a scratch config dir shows the staging mount in the `docker run` args, a loop process while it runs, and no loop after it exits.
3. Docs. Proof: help, README and comment say "staging copy" and name the 5-second sync.
4. Full lib and hooks suites green; merge to `main`, push.

## Acceptance Checklist

- [x] REQ-1, REQ-2: `run.sh --claude-auth` mounts the staging file and seeds it; a missing host file still fails loudly. — verified: `lib/test_claude_auth.py` (stub docker): staging mount in the `docker run` args, staging holds the host content, missing host file exits 1 before `docker run`; a seed failure falls back to the direct mount with a warning.
- [x] REQ-3, REQ-4: pass decisions and in-place copies, per the unit tests. — verified: `lib/test_claude_auth_sync.py`, 16 tests: each pass branch, invalid JSON skipped, missing host untouched and not recreated, destination inode unchanged.
- [x] REQ-5: the loop runs while the box runs and stops with `run.sh`; two passes never overlap. — verified: loop seen while the stub docker ran and gone after `run.sh` exited; a blocked lock holds a second pass; the loop exits when its parent dies (mutation-checked).
- [x] REQ-6: no credential content in any output; a failing pass does not stop the loop. — verified: a marker in the fake credentials never appears in any output; the loop survives a write error and logs it once.
- [x] REQ-7: help, README and comment updated. — verified: help, README row and the comment above the mount describe the staging copy and the 5-second sync.
- [x] Tests pass: `python3 -m unittest discover -s claude-docker/lib` and `-s claude-docker/hooks`. — verified: lib 138 tests OK, hooks 64 tests OK.
