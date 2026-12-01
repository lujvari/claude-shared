# 0016 — Owner commands report a compose failure in one line

**Status:** approved

## Purpose

`stage_broker.py check` and `approve` run `docker compose config` on the stack's files. When that fails (a missing file, a bad compose file) the owner gets a Python traceback, while a box asking for `up` gets the same failure as one clean line. The first live `up` after 0011 hit exactly this: `stage.json` still named `stage.yml` by its old path, and `check` answered with a traceback.

## Requirements

- REQ-1: when `docker compose config` fails during `check` or `approve`, the CLI SHALL print `docker compose config failed: <stderr>` on one line to stderr and exit 2, with no traceback.

## Scenarios

### Scenario: Missing compose file
- **Given** `stacks/myentrypoint/stage.json` names a `stage.yml` that does not exist
- **When** the owner runs `stage_broker.py check myentrypoint`
- **Then** it prints `docker compose config failed: …no such file or directory` and exits 2

## Decisions

- The runner raises `approval.ComposeError`, a `RuntimeError` subclass, so the service's existing `RuntimeError` handling is unchanged and the CLI catches only this failure, not every `RuntimeError`.

## Out of scope

- Rewriting `files` paths when the broker home moves; a `stage.json` that names a file inside the old code tree is fixed by hand.
