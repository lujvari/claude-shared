# Plan 0015 — Stage for every box that has a stack

**Spec:** specs/0015-stage-by-default.md
**Effort:** simple
**Status:** done

## Changes

- `tools/stage-broker/stage_broker.py` — `lookup DIR` subcommand; docstring.
- `tools/stage-broker/test_cli.py` — lookup tests.
- `claude-docker/run.sh`, `claude-docker/lib/stage.sh` — REQ-2 and REQ-3, in cd-tools (read-only in cd-stage); sent by bus via the host. Builds on 0013 REQ-5 (pinned broker path).
- `specs/CURRENT.md`, `OPEN.md`.

## Steps

1. `lookup` and tests here; whole suite.
2. CURRENT.md, OPEN.md; commit by path; send REQ-2/3 to the host for cd-tools.
3. Owner on WSL: `install` from the tree so the pinned copy has `lookup`.
4. Live, after REQ-2/3: plain `cd-mep` is staged; a box with no stack launches unchanged; a second `cd-mep` warns and launches unstaged. — verified 2026-12-01: `cd-mep` got `up`/`status`/`down` replies; `cd-tools` launched with no stage line; a second `cd-mep` printed `no stage for myentrypoint: a live box already has the key myEntryPoint; launching without it` and had an empty `STAGE_QUEUE`.

## Acceptance Checklist

- [x] REQ-1: unit tests — match prints the project and exits 0; a symlinked path to the same folder matches; no match exits 1 with no output; two stacks on one folder exit 2 naming both; a stack folder without `stage.json` or with bad JSON is skipped. — verified: `test_cli.Lookup` (6 tests) pass; full suite 145 OK, 12 skipped as before.
- [x] REQ-2: unit tests (`lib/test_stage.py`: lookup match, silent no-match, `--no-stage` parsed) and a stubbed `run.sh` smoke (plain launch looks up, registers, sets `STAGE_QUEUE`; `--no-stage` makes no broker call; no match launches silently) pass in cd-tools; live check in step 4 still open.
- [x] REQ-3: unit tests (several stacks, bad name, broker error, missing broker, held lock, running container, refused registration: one warning each, key lock released) and the `run.sh` smoke (second box warns and launches unstaged; explicit `--stage` still exits 1) pass in cd-tools; live check in step 4 still open.
