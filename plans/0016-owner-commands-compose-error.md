# Plan 0016 — Owner commands report a compose failure in one line

**Spec:** specs/0016-owner-commands-compose-error.md
**Effort:** simple
**Status:** approved

## Changes

- `tools/stage-broker/approval.py` — `ComposeError(RuntimeError)`, raised by `compose_config`.
- `tools/stage-broker/stage_broker.py` — `main` catches `approval.ComposeError`: one line to stderr, exit 2.
- `tools/stage-broker/test_cli.py` — `check` and `approve` with a failing runner.
- `specs/CURRENT.md`.

## Steps

1. Test first (fails with a traceback), then the change; whole suite.
2. CURRENT.md; commit by path.
3. Owner on WSL: `install`, then `check` on a stack prints `ok` (proves the pinned copy still runs).

## Acceptance Checklist

- [x] REQ-1: `test_cli` — `check` and `approve` with a runner raising `ComposeError` print one line and exit 2. — verified: `Cli.test_compose_failure_is_one_line` fails before the change, passes after; suite 147 OK, 12 skipped.
