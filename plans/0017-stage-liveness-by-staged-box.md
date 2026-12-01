# Plan 0017 — A registration lives only while its staged box runs

**Spec:** specs/0017-stage-liveness-by-staged-box.md
**Effort:** simple
**Status:** done

## Changes

- `tools/stage-broker/stack.py` — `live_boxes` reads `claude-docker.stage-key`, dropping empty values.
- `tools/stage-broker/test_stack.py` — label and empty-value tests.
- `claude-docker/run.sh` — `--label "claude-docker.stage-key=${STAGE_KEY:-}"` next to `bus-key` (REQ-1, cd-tools; read-only in cd-stage); sent by bus via the host.
- `specs/CURRENT.md`, `OPEN.md`.

## Steps

1. REQ-2 test first, then `live_boxes`; whole suite.
2. CURRENT.md, OPEN.md; commit by path; send REQ-1 to the host for cd-tools.
3. After REQ-1 lands, with no staged box running: owner runs `install` on WSL.
4. Live: a staged `cd-mep` keeps its stack across a reaper pass (`status` still replies after two minutes); `docker inspect` shows `claude-docker.stage-key` on a staged box and an empty one on an unstaged box. — verified 2026-12-01 after `install` (only `stack.py` changed): a staged `cd-mep` answered `status` with the same ports before and after a 3-minute wait, then `down`; `docker ps` showed `stage=myEntryPoint` on it and an empty `stage=` on the nine other boxes.

## Acceptance Checklist

- [x] REQ-1: `run.sh` labels a staged box with its key and an unstaged box with an empty value (cd-tools; stubbed `run.sh` smoke). — verified: `test_stage.StageKeyLabelTest` fails without the label line, passes with it; lib suite 101 OK, 1 skipped.
- [x] REQ-2: unit test — `live_boxes` returns the non-empty `claude-docker.stage-key` values and ignores `bus-key`. — verified: `test_stack.LiveBoxes` fails before the change, passes after; suite 148 OK, 12 skipped.
