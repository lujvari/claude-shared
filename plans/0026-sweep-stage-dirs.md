# Plan 0026 — Sweep leftover launch stage dirs

**Spec:** specs/0026-sweep-stage-dirs.md

**Status:** done

## Steps

1. New `claude-docker/lib/stage-dirs.sh` with `stage_dirs_sweep ROOT`: PID check via `kill -0` for dirs with `.owner`; for dirs without, `find -mmin +1440`, then one `docker ps -q --filter label=claude-docker.box`; remove them only if it succeeds and lists nothing; every failure is swallowed.
2. `claude-docker/run.sh`: source it, call `stage_dirs_sweep "$stage_root"` before `mktemp`, write `$$` to `$stage/.owner` after.
3. `claude-docker/lib/test_stage_dirs.py` (unittest, stub `docker` on PATH): both spec scenarios plus "docker missing keeps legacy dirs". Proof: the suite passes, and `bash -n run.sh`.
4. `specs/CURRENT.md` line, README note beside the stage-dir text if any, `OPEN.md` item dropped, spec and plan to done.

## Acceptance

- [x] Scenarios pass in `lib/test_stage_dirs.py`
- [x] Existing `lib/test_*.py` still pass
- [ ] First live launch on WSL clears the 175 — waived: owner policy, fix on first failure in use
