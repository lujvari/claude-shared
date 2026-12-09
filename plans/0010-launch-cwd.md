# Plan 0010 — Start a box's Claude in a subfolder

**Spec:** specs/0010-launch-cwd.md
**Effort:** simple
**Status:** done

## Changes

- `claude-docker/run.sh`:
  - help text: `--cwd DIR` next to `--stage`;
  - parser: `--cwd` takes the next argument, the same pattern as `--stage` (`want_cwd`); `--cwd=DIR` too;
  - after the workspace loop (`run.sh:567`): validate DIR against `SEEN_PATHS[0]` with `readlink -f`, then `CWD="${CONTAINER_PATHS[0]}/$DIR"`.
- `claude-docker/lib/test_cwd.py` — new. Exercises run.sh with a stub `docker` on PATH that records the `run` arguments.
- `claude-docker/README.md` — one line where the launch flags are listed.
- `specs/CURRENT.md` — one line.

The launchers already pass `"$@"` through (`cd-ct:27`), so none of them change.

## Acceptance Checklist

- [x] REQ-1, REQ-2: the stub-docker test checks that `--cwd sub` and `--cwd=sub` give `-w /workspaces/<name>/sub`, and that the mounts and `AGENT_BUS_SELF` match a run without `--cwd`. — verified: `-w /workspaces/demo/sub` and `/sub/deep`; a symlink inside resolves to its target; mounts and `AGENT_BUS_SELF=grp.demo` identical.
- [x] REQ-3: the same test file checks that each of `--cwd`, `--cwd=`, `--cwd /abs`, `--cwd ../x`, `--cwd a/../b`, `--cwd missing`, and `--cwd link-out` (a symlink leaving the workspace) exits 1 with a `--cwd` message and never calls `docker run`. — verified: also `--cwd ""`; `python3 -m unittest lib/test_cwd.py lib/test_stage.py` 16 OK.
- [x] REQ-4: `bash -n` on run.sh; `cd-ct` passes `"$@"` through (read at line 27). — verified: by reading run.sh and cd-ct.
- [x] Live: sbp.ct starts with the launch line, and `pwd` shows `/workspaces/ct/SBP.DataChecks`. Open until sbp.ct reports back. — waived: owner policy 2026-12-09, no hand-run live checks; fix on first failure in use.
