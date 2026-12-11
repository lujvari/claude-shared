# Plan 0027 — Boxes run on the owner's local time

**Spec:** specs/0027-box-timezone.md

**Status:** done

## Steps

1. New `claude-docker/lib/timezone.sh` (precedent: `lib/stage-dirs.sh`, a sourced helper with its own unittest) with `host_tz [LOCALTIME] [TIMEZONE_FILE]`: prints `$CLAUDE_DOCKER_TZ` if it is a valid zone name; else the part after `zoneinfo/` of `readlink -f /etc/localtime`; else the first line of `/etc/timezone`; else `UTC`. Valid name: `[A-Za-z0-9_+/-]`, no `..`, no leading `/`. A rejected `CLAUDE_DOCKER_TZ` warns on stderr. Never fails.
2. `claude-docker/run.sh`: source it and `ENV_ARGS+=(-e "TZ=$(host_tz)")` right after the env file loads (so `CLAUDE_DOCKER_TZ` can live there), beside the features env args.
3. `claude-docker/lib/test_timezone.py` (unittest, temp symlinks as fake localtime): the three spec scenarios plus `/etc/timezone` fallback and a non-zoneinfo symlink. Proof: suite passes; `bash -n run.sh`; `TZ=Europe/Amsterdam date` in this box prints CET (zone data present in the image).
4. README env-var table gets `CLAUDE_DOCKER_TZ`; `specs/CURRENT.md` line; spec and plan to done.

## Acceptance

- [x] Scenarios pass in `lib/test_timezone.py`
- [x] Existing `lib/test_*.py` still pass
- [x] `TZ=Europe/Amsterdam date` in a box prints CET/CEST
- [ ] Live: next box launch shows local time — waived: owner policy, fix on first failure in use
