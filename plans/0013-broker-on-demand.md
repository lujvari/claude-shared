# Plan 0013 — Stage broker on demand, from a pinned copy

**Spec:** specs/0013-broker-on-demand.md
**Effort:** standard
**Status:** done

## Changes

- `tools/stage-broker/stage_broker.py` — `install` subcommand; bus default from `install.json` beside the code; `watch` takes `<home>/watch.lock` (fcntl, non-blocking) and `--idle-exit S`; docstring.
- `tools/stage-broker/service.py` — `Service.idle()`: no registry entry and no `runs/*.json`.
- `tools/stage-broker/test_cli.py` — tests for install (copy, report, refusal from bin, bus recorded and used), lock, idle exit.
- `claude-docker/launchers/_lib.sh`, `claude-docker/lib/stage.sh` — REQ-5, done in cd-tools (claude-docker is read-only in cd-stage); request goes by bus via the host.
- `specs/CURRENT.md`, `OPEN.md`.

## Steps

1. Broker code and tests here; prove with the whole suite.
2. CURRENT.md, OPEN.md; commit claude-shared by path; send REQ-5 to the host for cd-tools.
3. Owner on WSL: stop the hand-run `watch`, run `install` from the tree, start `watch` from `~/.stage-broker/bin` until REQ-5 lands.
4. Live, after REQ-5: `cd-mep --stage myentrypoint` with no `watch` running gets a `status` reply; a second `--stage` box leaves one `watch` process; ten minutes after the last box exits, `watch` is gone. — verified 2026-12-01: the only `watch` serving the staged `cd-mep` was the launcher's `--idle-exit 600` one; with two `cd-mep` boxes `pgrep -fc` printed 1; after the last registration went (13:32:48Z) no `watch` was left at 13:47Z. The first idle attempt was blocked by a stale registration, see 0017.

## Acceptance Checklist

- [x] REQ-1: unit tests — install into a temp home reports added, then unchanged, then changed after a source edit and removed after a source delete; test files not copied; `install.json` holds source and bus; run from `<home>/bin` exits 2; audit has an `install` record. — verified: `test_cli.OnDemand` install tests pass.
- [x] REQ-2: unit test — main run from a folder holding `install.json` uses its bus when no env or argument is given. — verified: `test_pinned_copy_uses_recorded_bus` passes.
- [x] REQ-3: unit test — with the lock held, `watch` exits 0 with "already" and serves nothing. — verified: `test_second_watch_exits` and `test_lock_released_after_watch` pass.
- [x] REQ-4: unit test — `watch --idle-exit 0` with an empty registry and no run files returns 0; with a registry entry it keeps serving (bounded by a fake that stops it). — verified: `test_idle_exit` and `test_registered_box_keeps_watch_alive` pass; full suite 139 OK, 12 skipped as before.
- [x] REQ-5: unit tests — missing pinned copy fails naming `install`; `stage_start` spawns `watch --idle-exit 600` with the bus dir, in its own session, stdin off the terminal, output to `~/.stage-broker/watch.log`, without fd 8 (mutation: dropping `8>&-` fails the test); default path is `~/.stage-broker/bin/stage_broker.py`. — unit tests pass in cd-tools; live check in step 4 still open.
