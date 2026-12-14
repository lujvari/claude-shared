# Plan 0028 — cd-e42 launcher

**Spec:** specs/0028-cd-e42-launcher.md
**Effort:** simple
**Status:** done

## Changes

- `claude-docker/launchers/cd-e42` — new, from the README "Adding one" template.
- `specs/CURRENT.md` — one line under Workspace mounts.

## Acceptance Checklist

- [x] REQ-1: `bash -n cd-e42`; with `CD_RUN` stubbed to echo its args, `cd-e42` prints `--claude-auth --gh <dev>/laslo/entry-42` and nothing else. — verified: stub printed `--claude-auth --gh <scratch dev>/laslo/entry-42 -- --continue`.
