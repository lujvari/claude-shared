# Plan 0011 — Stage broker state outside the code tree

**Spec:** specs/0011-broker-state-home.md
**Effort:** simple
**Status:** done

## Changes

- `tools/stage-broker/stage_broker.py` — `main()` resolves home as argument, then `STAGE_BROKER_HOME`, then `~/.stage-broker`; refuses (exit 2) a home equal to or under the code directory, before anything is opened. Docstring names the new default.
- `tools/stage-broker/test_cli.py` — tests for the default, env precedence, and the refusal (home equal to the code dir and below it).
- `specs/CURRENT.md` — one line for the broker home.
- `OPEN.md` — state item narrowed to the owner's move and the live check.

## Steps

1. Code and tests; prove with `python3 -m unittest` in `tools/stage-broker` (whole suite).
2. CURRENT.md and OPEN.md; commit claude-shared by path.
3. Owner, on WSL: stop `watch`, move the state, restart `watch`.
4. Live check (cd-stage + cd-mep): no state in `ls /workspaces/stage-broker`; `cd-mep --stage myentrypoint` gets an `up` reply; `stage_broker.py verify` passes on the moved audit log.

## Acceptance Checklist

- [x] REQ-1: unit test — no argument, no env, `HOME` set to a temp dir: the audit log is created under `<HOME>/.stage-broker`; with `STAGE_BROKER_HOME` set, under that instead. — verified: `test_cli.Home` default and env tests pass.
- [x] REQ-2: unit test — `STAGE_BROKER_HOME` set to the code dir, and to `<code dir>/x`: exit 2, reason printed, no `audit/` created. — verified: probe dir under the code tree not created; full suite 132 tests OK (12 skipped, as before).
- [x] REQ-3: live — after the owner's move, `ls /workspaces/stage-broker` in cd-stage lists only code, tests and `__pycache__`; `up` reply in cd-mep. — verified 2026-12-01: cd-stage lists only code, tests and `__pycache__`; a staged `cd-mep` box got `up`, `status` and `down` replies once `stage.json` named `stage.yml` under `~/.stage-broker` (it still held the relative path into the old code tree).
- [x] REQ-4: `grep` shows `~/.stage-broker` in the docstring and CURRENT.md. — verified.
